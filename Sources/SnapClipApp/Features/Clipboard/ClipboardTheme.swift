import AppKit
import SnapClipCore
import SwiftUI

// MARK: - Typography

enum ClipboardType {
    static let searchSize: CGFloat = 18
    static let bodySize: CGFloat = 13
    static let calloutSize: CGFloat = 12
    static let captionSize: CGFloat = 11

    static func body(_ weight: Font.Weight = .regular) -> Font { .system(size: bodySize, weight: weight) }
    static func callout(_ weight: Font.Weight = .regular) -> Font { .system(size: calloutSize, weight: weight) }
    static func caption(_ weight: Font.Weight = .regular) -> Font { .system(size: captionSize, weight: weight) }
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
                colors: [
                    Color(red: 0.15, green: 0.17, blue: 0.22, opacity: 0.52),
                    Color(red: 0.09, green: 0.10, blue: 0.14, opacity: 0.60)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(0.29),
                Color(red: 0.96, green: 0.98, blue: 1, opacity: 0.16)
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

    /// ~4.5:1 on the frosted background in both appearances.
    var secondaryText: Color {
        if increasedContrast { return isDark ? Color.white.opacity(0.80) : Color.black.opacity(0.78) }
        return isDark ? Color.white.opacity(0.72) : Color.black.opacity(0.60)
    }

    /// Used for timestamps, hints and other de-emphasised text. Never below ~3:1.
    var tertiaryText: Color {
        if increasedContrast { return isDark ? Color.white.opacity(0.66) : Color.black.opacity(0.64) }
        return isDark ? Color.white.opacity(0.60) : Color.black.opacity(0.52)
    }

    var subtleSurface: Color {
        isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)
    }

    var subtleSurfaceHover: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
    }

    var selectedSegmentFill: Color {
        isDark ? Color.white.opacity(0.13 * boost) : Color.black.opacity(0.075 * boost)
    }

    // The narrow leading bar carries the accent. Keep the material visible under the row.
    var selectedRowFill: Color {
        isDark ? Color.white.opacity(0.085 * boost)
            : Color(red: 0.16, green: 0.30, blue: 0.43).opacity(0.045 * boost)
    }

    var hoveredRowFill: Color {
        isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045)
    }

    var cardBorder: Color {
        isDark ? Color.white.opacity(0.09 * boost) : Color.black.opacity(0.08 * boost)
    }

    var imageBackdropFill: Color {
        isDark ? Color.black.opacity(0.28) : Color.black.opacity(0.04)
    }

    var imageFrameBorder: Color {
        isDark ? Color.white.opacity(0.15 * boost) : Color.black.opacity(0.15 * boost)
    }

    var keycapFill: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.046)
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

// MARK: - Scrolling

extension View {
    /// Leave enough scroll range for the last line to clear the fading edge,
    /// including when a keyboard selection is revealed with scrollTo.
    func clipboardBottomFade(_ height: CGFloat, reserveSpace: Bool = true) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if reserveSpace { Color.clear.frame(height: height).allowsHitTesting(false) }
        }
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
            }
        }
    }
}

// MARK: - Controls

struct FilterTabButton: View {
    let title: String
    let count: Int
    let isSelected: Bool
    let namespace: Namespace.ID
    let theme: ClipboardGlassTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                .foregroundStyle(foreground)
                .padding(.horizontal, 9)
                .frame(minWidth: 48, minHeight: 25)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.selectedSegmentFill)
                            .matchedGeometryEffect(id: "ActiveFilterTab", in: namespace)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.hoveredRowFill)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering { isHovered = hovering }
        }
        .accessibilityLabel(L10n.Clipboard.filterSummary(title, count: count))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var foreground: Color {
        if isSelected { return .primary }
        return isHovered || theme.increasedContrast ? .primary : theme.secondaryText
    }
}

/// Quick Look exposes Return without drawing a second prominent action.
struct ClipboardSubmitButton: View {
    let title: String
    let theme: ClipboardGlassTheme
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(ClipboardType.callout(.medium))
                Image(systemName: "return")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .frame(height: 25)
            .background(isHovered ? theme.hoveredRowFill : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
    }
}

enum MinimalButtonStyleKind {
    case secondary
    case subtle
}

struct MinimalButton: View {
    let title: String
    var systemImage: String? = nil
    var style: MinimalButtonStyleKind = .secondary
    var compact: Bool = false
    let theme: ClipboardGlassTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 6.5 : 8, style: .continuous)
        Button(action: action) {
            HStack(spacing: compact ? 4 : 5.5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 10 : 11))
                }
                Text(title)
                    .font(compact ? ClipboardType.caption() : ClipboardType.callout())
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 4 : 6)
            .background(isHovered ? theme.subtleSurfaceHover : theme.subtleSurface, in: shape)
            .overlay(shape.strokeBorder(theme.hairline, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
    }

    private var foregroundColor: Color {
        if isHovered { return .primary }
        switch style {
        case .secondary: return .primary.opacity(0.88)
        case .subtle: return theme.secondaryText
        }
    }
}

private struct ClipboardActionIcon: View {
    let systemImage: String
    let size: CGFloat
    let iconSize: CGFloat
    let theme: ClipboardGlassTheme
    @State private var isHovered = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: iconSize))
            .foregroundStyle(isHovered ? Color.primary : theme.secondaryText)
            .frame(width: size, height: size)
            .background(isHovered ? theme.subtleSurfaceHover : .clear, in: Circle())
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

struct MinimalIconButton: View {
    let systemImage: String
    let accessibilityTitle: String
    var size: CGFloat = 28
    var iconSize: CGFloat = 12
    let theme: ClipboardGlassTheme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ClipboardActionIcon(systemImage: systemImage, size: size, iconSize: iconSize, theme: theme)
        }
        .buttonStyle(.plain)
        .help(accessibilityTitle)
        .accessibilityLabel(accessibilityTitle)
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

    var body: some View {
        Menu {
            content()
        } label: {
            ClipboardActionIcon(systemImage: systemImage, size: size, iconSize: iconSize, theme: theme)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(accessibilityTitle)
        .accessibilityLabel(accessibilityTitle)
    }
}

struct KeycapLabel: View {
    let key: String
    let theme: ClipboardGlassTheme

    var body: some View {
        Text(key)
            .font(ClipboardType.caption(.medium))
            .foregroundStyle(theme.secondaryText)
            .padding(.horizontal, 5)
            .frame(height: 18)
            .background(theme.keycapFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(theme.hairline, lineWidth: 0.5)
            )
    }
}

// MARK: - Glyphs

enum ClipboardGlyph {
    static let copy = "doc.on.doc"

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
