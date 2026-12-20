import AppKit
import Observation
import SnapClipCore
import SwiftUI

/// One reader per presentation. Only the reading position survives a trip back to the list.
@MainActor
@Observable
final class ClipboardReaderState {
    private(set) var item: ClipboardItem
    let isCode: Bool
    let startLocation: ClipboardReadingPosition?
    let restoreSearch: Bool
    var isFormatting = false
    var hasSelection = false
    private(set) var isFinding: Bool
    private(set) var find: ClipboardReaderSearch
    var query: String { find.request.query }
    var matches: [NSRange] { find.matches }
    var matchIndex: Int { find.index }
    @ObservationIgnored weak var editor: ReaderTextView?
    @ObservationIgnored weak var findField: NSTextField?

    init(item: ClipboardItem, isCode: Bool, query: String, startLocation: ClipboardReadingPosition?, restoreSearch: Bool) {
        self.item = item
        self.isCode = isCode
        self.startLocation = startLocation
        self.restoreSearch = restoreSearch
        self.find = ClipboardReaderSearch(query: query)
        self.isFinding = !query.isEmpty
    }

    func beginFind() {
        isFormatting = false
        isFinding = true
        findField?.selectText(nil)
    }

    /// Resolve the immutable history payload once, scoped to this reader only.
    /// Selection ranges and transfers must both refer to the complete string.
    func load(from store: ClipboardStore) async -> Bool {
        guard item.isTextContentTruncated else { return item.textContent != nil }
        guard let text = await store.loadText(for: item), !Task.isCancelled else { return false }
        item.textContent = text
        item.isTextContentTruncated = false
        return true
    }

    func endFind() {
        isFinding = false
        updateQuery("")
        if let editor { editor.window?.makeFirstResponder(editor) }
    }

    func updateQuery(_ newValue: String) {
        find.update(newValue)
        editor?.needsDisplay = true
    }

    func search(in text: String) async {
        let request = find.request
        guard !request.query.isEmpty else { return }
        do { try await Task.sleep(for: .milliseconds(70)) } catch { return }
        let found = await ClipboardSearchHighlighter.readerMatches(of: request.query, in: text)
        if let first = find.finish(found, for: request) { editor?.reveal(first) }
    }

    func step(by delta: Int) {
        if let match = find.step(by: delta) { editor?.reveal(match) }
    }
}

struct ClipboardTextReader: View {
    let state: ClipboardReaderState
    let coordinator: AppCoordinator
    let theme: ClipboardGlassTheme
    let relativeTime: String
    let feedback: String?
    let onBack: () -> Void
    let onCopy: () -> Void

    @AppStorage("clipboard.reader.fontSize") private var fontSize = 16
    @AppStorage("clipboard.reader.relaxed") private var relaxed = true
    @AppStorage("clipboard.reader.serif") private var serif = false
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            theme.hairline.frame(height: 0.5)
            if state.isFinding {
                findBar
                theme.hairline.frame(height: 0.5)
            }
            Group {
                if !state.item.isTextContentTruncated, let text = state.item.textContent {
                    ClipboardReaderTextView(
                        state: state, text: text, fontSize: fontSize, relaxed: relaxed, serif: serif
                    )
                    // The native editor already leaves 22 pt below the last line.
                    .clipboardBottomFade(16, reserveSpace: false)
                    .task(id: state.find.request) { await state.search(in: text) }
                } else if failed {
                    VStack(spacing: 12) {
                        Text(L10n.Clipboard.textUnavailable).foregroundStyle(theme.secondaryText)
                        Button(L10n.Common.retry) { retry += 1 }
                    }
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel(L10n.Common.loading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(theme.isDark ? 0.18 : 0.37))
        .overlay(alignment: .topTrailing) {
            if state.isFormatting {
                ZStack(alignment: .topTrailing) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { state.isFormatting = false }
                    typography
                        .padding(.top, 44)
                        .padding(.trailing, 20)
                }
            }
        }
        .task(id: retry) {
            failed = false
            let loaded = await state.load(from: coordinator.store)
            guard !Task.isCancelled else { return }
            failed = !loaded
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.backward").font(.system(size: 12, weight: .medium))
                    Text(L10n.Settings.history)
                }
                .padding(.horizontal, 5)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.Clipboard.backToHistory)
            .help(L10n.Clipboard.backToHistory + " (Esc)")
            .fixedSize()
            theme.hairline.frame(width: 0.5, height: 16).padding(.horizontal, 5)
            if let bundleID = state.item.sourceAppBundleID, !bundleID.isEmpty {
                ClipboardRowAppIcon(bundleID: bundleID, fallbackSymbolName: "doc.text", theme: theme)
            }
            Text(state.item.sourceAppName ?? state.item.kind.displayName)
                .fontWeight(.medium)
                .foregroundStyle(.primary)
                .truncationMode(.tail)
            Text(relativeTime)
                .foregroundStyle(theme.tertiaryText)
                .fixedSize()
            if let count = state.item.fullTextCharacterCount ?? state.item.textContent?.count {
                Text(L10n.Clipboard.characterCount(count))
                    .monospacedDigit()
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if let feedback {
                Text(feedback).font(ClipboardType.caption()).help(feedback)
            }
            Button {
                state.isFormatting.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(verbatim: "A").font(.system(size: 12, weight: .medium))
                    Text(verbatim: "A").font(.system(size: 16, weight: .medium))
                }
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.Clipboard.readerType)
            .help(L10n.Clipboard.readerType)
            MinimalIconButton(
                systemImage: "magnifyingglass", accessibilityTitle: L10n.Clipboard.findInText + " (⌘F)",
                size: 28, iconSize: 14, theme: theme
            ) {
                if state.isFinding { state.endFind() } else { state.beginFind() }
            }
            MinimalIconButton(
                systemImage: ClipboardGlyph.copy,
                accessibilityTitle: state.hasSelection ? L10n.Clipboard.copySelection : L10n.Clipboard.copyFullText,
                size: 28, iconSize: 14, theme: theme, action: onCopy
            )
        }
        .font(.system(size: 12.5))
        .lineLimit(1)
        .foregroundStyle(theme.secondaryText)
        .padding(.horizontal, 17)
        .frame(height: 51)
    }

    private var findBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            ReaderFindField(state: state)
                .frame(maxWidth: .infinity)
            if !state.query.isEmpty && !state.find.isPending {
                Text(state.matches.isEmpty ? L10n.Clipboard.noHits : "\(state.matchIndex + 1) / \(state.matches.count)")
                    .font(ClipboardType.callout().monospacedDigit())
                    .fixedSize()
            }
            Group {
                MinimalIconButton(systemImage: "chevron.up", accessibilityTitle: L10n.Clipboard.previousHit + " (⇧⌘G)", theme: theme) {
                    state.step(by: -1)
                }
                MinimalIconButton(systemImage: "chevron.down", accessibilityTitle: L10n.Clipboard.nextHit + " (⌘G)", theme: theme) {
                    state.step(by: 1)
                }
            }
            .disabled(state.matches.isEmpty)
            MinimalIconButton(systemImage: "xmark", accessibilityTitle: L10n.Clipboard.endFind, theme: theme) {
                state.endFind()
            }
        }
        .foregroundStyle(theme.secondaryText)
        .padding(.horizontal, 19)
        .frame(height: 39)
        .background(theme.hoveredRowFill)
    }

    private var typography: some View {
        VStack(spacing: 10) {
            HStack {
                MinimalIconButton(systemImage: "minus", accessibilityTitle: L10n.Clipboard.smallerText, theme: theme) {
                    fontSize -= 1
                }
                .disabled(fontSize <= 13)
                Spacer()
                Text(verbatim: "\(fontSize) pt").monospacedDigit()
                Spacer()
                MinimalIconButton(systemImage: "plus", accessibilityTitle: L10n.Clipboard.largerText, theme: theme) {
                    fontSize += 1
                }
                .disabled(fontSize >= 21)
            }
            Picker(L10n.Clipboard.readerSpacing, selection: $relaxed) {
                Text(L10n.Clipboard.tightSpacing).tag(false)
                Text(L10n.Clipboard.looseSpacing).tag(true)
            }
            if !state.isCode {
                Picker(L10n.Clipboard.readerFont, selection: $serif) {
                    Text(L10n.Clipboard.systemFont).tag(false)
                    Text(L10n.Clipboard.serifFont).tag(true)
                }
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .tint(.gray)
        .font(ClipboardType.callout())
        .frame(width: 184)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.modalBorder, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
    }
}

/// Keep this editor separate from the history field, including composition and undo.
private struct ReaderFindField: NSViewRepresentable {
    let state: ClipboardReaderState

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.reader = state
        field.delegate = field
        field.placeholderString = L10n.Clipboard.findInText
        field.setAccessibilityLabel(L10n.Clipboard.findInText)
        field.isBordered = false
        field.focusRingType = .none
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.stringValue = state.query
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        state.findField = field
        return field
    }

    func updateNSView(_ field: Field, context: Context) {}

    final class Field: NSTextField, NSTextFieldDelegate {
        weak var reader: ClipboardReaderState?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, stringValue.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self, self.window != nil, self.reader?.isFinding == true else { return }
                self.selectText(nil)
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            if (currentEditor() as? NSTextView)?.hasMarkedText() != true {
                reader?.updateQuery(stringValue)
            }
        }
    }
}
