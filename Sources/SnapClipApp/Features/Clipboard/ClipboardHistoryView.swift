import AppKit
import SnapClipCore
import SwiftUI

struct ClipboardHistoryView: View {
    static let defaultPanelSize = NSSize(width: 662, height: 442)
    static let panelCornerRadius: CGFloat = 22

    let coordinator: AppCoordinator
    let panelState: ClipboardPanelState
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterTabNamespace

    private var searchQuery: String { panelState.searchQuery }
    @State private var selectedKind: ClipboardContentKind? = nil
    @State private var selectedItemID: UUID?
    @State private var rowWidth = Self.defaultPanelSize.width - 2 * ClipboardRowLayout.listInset
    @State private var detailRequested = false
    @State private var readerPositions: [UUID: ClipboardReadingPosition] = [:]
    @State private var textSelection: ClipboardInlineText.Selection?
    @State private var history = ClipboardHistoryIndex()
    @State private var summaryPages = ClipboardSummaryPages()
    @State private var rowCache = ClipboardRowCache()
    @State private var keyboardScrollTick: Int = 0
    @State private var prependAnchor: UUID?
    @State private var referenceDate = Date()
    @State private var inlineToastMessage: String?
    @State private var inlineToastTask: Task<Void, Never>?
    @State private var searchFailed = false
    @State private var searchCommands = ClipboardSearchCommands()
    @State private var selectionToRestore: UUID?

    var body: some View {
        ClipboardThemeReader { theme in
            Group {
                if panelState.isDormant {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    activePanelBody(theme: theme)
                }
            }
            .onChange(of: panelState.isDormant) { _, isDormant in
                if isDormant {
                    releaseTransientViewState()
                }
            }
        }
    }

    @ViewBuilder
    private func activePanelBody(theme: ClipboardGlassTheme) -> some View {
        let activeItem = currentActiveItem
        let activeID = activeItem?.id
        let activeTrait = activeItem.map { rowCache.traits(for: $0).value } ?? .plain
        let shape = RoundedRectangle(cornerRadius: Self.panelCornerRadius, style: .continuous)

        VStack(spacing: 0) {
            topHeaderArea(theme: theme)
            hairlineHorizontal(theme: theme)
            historyList(activeID: activeID, theme: theme)
                .allowsHitTesting(!hasStaleResults || searchFailed)
        }
        .disabled(panelState.isShowingQuickLook || panelState.confirmation != nil)
        // Keep the list mounted, including its scroll position and the expanded row.
        .opacity(panelState.reader == nil ? 1 : 0)
        .allowsHitTesting(panelState.reader == nil && panelState.recognitionMode == nil && !panelState.isShowingShortcutsHelp)
        .accessibilityHidden(panelState.isShowingQuickLook || panelState.confirmation != nil ||
                             panelState.recognitionMode != nil || panelState.isShowingShortcutsHelp)
        .frame(
            minWidth: ClipboardPanelController.minPanelSize.width,
            minHeight: ClipboardPanelController.minPanelSize.height
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            shape.fill(theme.windowTintGradient)
        }
        .overlay {
            if let confirmation = panelState.confirmation {
                ZStack {
                    theme.scrim.contentShape(Rectangle()).onTapGesture { panelState.confirmation = nil }
                    Group {
                        switch confirmation {
                        case .exclusion(let request):
                            ClipboardExclusionConfirmation(request: request, onCancel: { panelState.confirmation = nil }) {
                                confirmExclusion(request)
                            }
                        case .clearUnpinned(let ids):
                            ClipboardClearConfirmation(
                                count: ids.count, onCancel: { panelState.confirmation = nil }, onConfirm: confirmClear
                            )
                        }
                    }
                    .background {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color(nsColor: .windowBackgroundColor))
                            .shadow(color: .black.opacity(0.2), radius: 22, y: 8)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.modalBorder, lineWidth: 0.75))
                }
            } else if let reader = panelState.reader {
                ClipboardTextReader(
                    state: reader, coordinator: coordinator, theme: theme,
                    relativeTime: Self.formatRelativeTime(reader.item.updatedAt, relativeTo: referenceDate),
                    feedback: inlineToastMessage, onBack: closeReader, onCopy: { transferReaderText(reader, .copyInlineText) }
                )
                .id(reader.item.id)
            } else if panelState.isShowingQuickLook, let item = activeItem {
                ClipboardQuickLookOverlay(
                    item: item,
                    trait: activeTrait,
                    imageURL: coordinator.store.imageURL(for: item),
                    relativeTime: Self.formatRelativeTime(item.updatedAt, relativeTo: referenceDate),
                    coordinator: coordinator,
                    theme: theme,
                    onClose: {
                        panelState.preview = nil
                    }
                )
                .transition(.opacity)
            } else if panelState.isShowingShortcutsHelp {
                ClipboardShortcutsOverlay(
                    returnAction: coordinator.effectiveClipboardReturnAction,
                    canPaste: coordinator.canPasteClipboard,
                    theme: theme,
                    onClose: {
                        panelState.isShowingShortcutsHelp = false
                    }
                )
                .transition(.opacity)
            }
        }
        .overlayPreferenceValue(ClipboardRecognitionAnchor.self) { anchor in
            if let mode = panelState.recognitionMode, let item = activeItem {
                ClipboardRecognitionPopover(
                    item: item, mode: mode, query: history.query, anchor: anchor,
                    coordinator: coordinator, theme: theme, onShowToast: showInlineToast
                )
                .id(item.id)
            }
        }
        .clipShape(shape)
        .overlay {
            ZStack {
                shape
                    .inset(by: 0.5)
                    .strokeBorder(theme.innerHighlightGradient, lineWidth: 0.75)
                shape
                    .strokeBorder(theme.outerBorder, lineWidth: 0.5)
            }
            .allowsHitTesting(false)
        }
        .onChange(of: panelState.presentationToken, initial: true) { _, _ in
            guard panelState.isPresented else { return }
            referenceDate = Date()
            searchCommands.cancel()
            panelState.onKeyCommand = { command in
                handleKeyCommand(command)
            }
            resetInteraction()
            selectedKind = nil
            selectionToRestore = nil
            refreshFilteredItems(resetSelection: true)
            panelState.focusSearch()
        }
        .onChange(of: activeID) { _, id in
            panelState.recognitionMode = nil
            if let reader = panelState.reader, reader.item.id != id { closeReader() }
        }
        .onChange(of: selectedItemID) { _, id in
            if textSelection?.source.id != id { textSelection = nil }
        }
        .onChange(of: panelState.isSearchFocused) { _, focused in
            if focused { textSelection = nil }
        }
        .onChange(of: searchQuery) { _, _ in
            guard panelState.isPresented else { return }
            selectionToRestore = nil
            refreshFilteredItems(resetSelection: true, debounce: true)
        }
        .onChange(of: selectedKind) { _, _ in
            guard panelState.isPresented else { return }
            selectionToRestore = nil
            refreshFilteredItems(resetSelection: true)
        }
        .onChange(of: coordinator.store.revision) { _, _ in
            guard panelState.isPresented else { return }
            referenceDate = Date()
            refreshFilteredItems(resetSelection: false)
        }
        .onChange(of: panelState.isPresented) { _, presented in
            if !presented {
                searchCommands.cancel()
                readerPositions.removeAll()
                resetInteraction()
                summaryPages.removeAll()
                clearInlineToast()
            }
        }
        .onChange(of: coordinator.clipboardUndoToken) { _, _ in
            guard panelState.isPresented else { return }
            if let id = selectionToRestore,
               coordinator.store.items.contains(where: { $0.id == id }) {
                selectedItemID = id
                history.reveal(id)
                keyboardScrollTick &+= 1
            }
            selectionToRestore = nil
            showInlineToast(L10n.Clipboard.restored)
        }
    }

    // MARK: - Structural Hairlines

    private func hairlineHorizontal(theme: ClipboardGlassTheme) -> some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(height: 0.5)
    }

    // MARK: - Top Header

    private func topHeaderArea(theme: ClipboardGlassTheme) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(theme.secondaryText)
                .font(.system(size: 17))
                .frame(width: 20)
                .contentShape(Rectangle())
                .onTapGesture { panelState.focusSearch() }
                .accessibilityHidden(true)

            ClipboardSearchField(state: panelState)
                .frame(maxWidth: .infinity)
                .frame(height: 28)

            if panelState.searchTask != nil, !history.ids.isEmpty {
                ProgressView().controlSize(.small)
            }
            if !searchQuery.isEmpty {
                MinimalIconButton(
                    systemImage: "xmark.circle.fill", accessibilityTitle: L10n.Clipboard.clearSearchShortcut,
                    size: 22, iconSize: 13, theme: theme, action: clearSearch
                )
            }

            feedback(theme: theme)

            HStack(spacing: 1) {
                filterTab(title: L10n.Clipboard.all, count: history.totalMatchCount, kind: nil, theme: theme)
                ForEach(ClipboardContentKind.allCases, id: \.self) { kind in
                    filterTab(
                        title: kind.displayName,
                        count: history.kindCounts[kind] ?? 0,
                        kind: kind,
                        theme: theme
                    )
                }
            }
            .fixedSize()

            optionsMenu(theme: theme)
                .padding(.leading, 3)
        }
        .padding(.leading, 21)
        .padding(.trailing, 16)
        .frame(height: 60)
    }

    private func clearSearch() {
        panelState.searchQuery = ""
        panelState.focusSearch()
    }

    private func filterTab(
        title: String,
        count: Int,
        kind: ClipboardContentKind?,
        theme: ClipboardGlassTheme
    ) -> some View {
        FilterTabButton(
            title: title,
            count: count,
            isSelected: selectedKind == kind,
            namespace: filterTabNamespace,
            theme: theme
        ) {
            setSelectedKind(kind)
        }
    }

    private func setSelectedKind(_ kind: ClipboardContentKind?) {
        panelState.focusSearch()
        if reduceMotion {
            selectedKind = kind
        } else {
            withAnimation(.snappy(duration: 0.18, extraBounce: 0)) {
                selectedKind = kind
            }
        }
    }

    // MARK: - Grouped history

    @ViewBuilder
    private func historyList(activeID: UUID?, theme: ClipboardGlassTheme) -> some View {
        if searchFailed {
            emptyStateView(theme: theme)
        } else if history.ids.isEmpty {
            if panelState.searchTask != nil || coordinator.store.revision < 0 {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyStateView(theme: theme)
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if history.loadedRange.lowerBound > 0, let first = history.ids[history.loadedRange].first {
                            Color.clear.frame(height: 1)
                                .task(id: first) {
                                    // A keyboard jump can briefly expose the opposite edge during layout.
                                    try? await Task.sleep(for: .milliseconds(20))
                                    guard !Task.isCancelled, history.ids[history.loadedRange].first == first else { return }
                                    prependAnchor = first
                                    history.loadPreviousPage()
                                }
                        }
                        ForEach(history.visibleSections) { group in
                            sectionHeader(group.section, theme: theme)
                                .id(group.section)

                            ForEach(group.ids, id: \.self) { id in
                                // Resolve row content only as the lazy stack makes it visible.
                                ClipboardLazyRow {
                                    if let item = displayedItem(id: id) {
                                        historyRow(item, activeID: activeID, theme: theme)
                                    }
                                }
                                .id(id)
                            }
                        }
                        if history.loadedRange.upperBound < history.ids.count {
                            Color.clear.frame(height: 1)
                                .task(id: history.loadedRange.upperBound) {
                                    try? await Task.sleep(for: .milliseconds(20))
                                    guard !Task.isCancelled else { return }
                                    history.loadNextPage()
                                }
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        guard width > 0 else { return }
                        rowWidth = width
                        if activeInlineText == nil { textSelection = nil }
                    }
                    .padding(.horizontal, ClipboardRowLayout.listInset)
                }
                .frame(maxWidth: .infinity)
                .clipboardBottomFade(28)
                .onChange(of: prependAnchor) { _, anchor in
                    guard let anchor else { return }
                    proxy.scrollTo(anchor, anchor: .top)
                    prependAnchor = nil
                }
                .onChange(of: keyboardScrollTick) { _, _ in
                    guard let targetID = selectedItemID else { return }
                    if targetID == history.ids.first, let first = history.visibleSections.first {
                        proxy.scrollTo(first.section, anchor: .top)
                    } else {
                        proxy.scrollTo(targetID)
                    }
                }
            }
        }
    }

    private struct RowRequest: Equatable {
        let presentation: Int
        let revision: Int
        let query: String
        let kind: ClipboardContentKind?
        let traits: ObjectIdentifier
    }

    private func historyRow(
        _ item: ClipboardItem,
        activeID: UUID?,
        theme: ClipboardGlassTheme
    ) -> some View {
        let traits = rowCache.traits(for: item)
        let row = rowModel(for: item, trait: traits.value)
        let selected = row.id == activeID
        let inline = row.inlineText(in: rowWidth)
        let needsReader = row.needsReader(in: rowWidth)
        let expanded = selected && detailRequested
        let detail = expanded ? ClipboardDetailPane(
            item: item, trait: traits.value, query: history.query,
            coordinator: coordinator, theme: theme,
            onShowToast: showInlineToast,
            isActive: { currentActiveItem?.id == item.id && detailRequested && !hasStaleResults },
            onTapText: { clickRow(item) },
            onResize: { if selectedItemID == item.id { keyboardScrollTick &+= 1 } }
        ) : nil
        return ClipboardRowView(
            row: row, isSelected: selected, showsImageDimensions: selected || history.kind == .image,
            returnAction: coordinator.effectiveClipboardReturnAction,
            detail: detail, inlineText: inline,
            selectedRange: selected ? selection(for: item)?.range : nil,
            needsReader: needsReader, theme: theme,
            loadMatch: { query in
                let image = item.kind == .image
                let match = await coordinator.store.loadMatchSnippet(
                    for: item, query: query, leadingContext: image ? 16 : 5, preserveFormatting: image
                )
                return image ? match?.matchingLine : match
            },
            onSelect: { clickRow(item) },
            onSelection: { range in
                guard let inline, selectedItemID == item.id, panelState.isPresented else { return }
                textSelection = inline.selection(range)
            },
            onCopy: { copyInPanel(item) },
            onSubmit: { submit(.submitPrimary, item: item) },
            onQuickSubmit: {
                guard !hasStaleResults, let slot = row.quickSlotIndex,
                      history.id(forQuickSlot: slot) == item.id else { return }
                _ = handleKeyCommand(.selectQuickSlot(slot))
            },
            onPin: { coordinator.store.enqueueTogglePin(id: item.id) },
            onDelete: { deleteItem(item) },
            onOpenQuickLook: { openQuickLook(for: item) },
            menuContent: { rowContextMenu(for: item, trait: traits.value, needsReader: needsReader) }
        )
        .equatable()
        .accessibilityActions {
            if let app = ClipboardSourceApp(sourceOf: item) { exclusionButton(for: app) }
        }
        .task(id: RowRequest(
            presentation: panelState.presentationToken, revision: coordinator.store.revision,
            query: history.query, kind: history.kind, traits: ObjectIdentifier(traits)
        )) {
            guard !Task.isCancelled, panelState.isPresented else { return }
            if item.isTextContentTruncated || item.isOCRTextTruncated {
                summaryPages.request(containing: item.id, history: history, store: coordinator.store)
            }
            await traits.verifyPath(presentation: panelState.presentationToken)
        }
    }

    private func sectionHeader(_ section: ClipboardRowSection, theme: ClipboardGlassTheme) -> some View {
        HStack(spacing: 5) {
            if section == .pinned {
                Image(systemName: ClipboardGlyph.pinToTopActive)
                    .foregroundStyle(theme.pinTint)
            }
            Text(section.title)
                .fixedSize()
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(theme.tertiaryText)
        .padding(.horizontal, 13)
        .padding(.bottom, 5)
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .bottomLeading)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func transferActions(for item: ClipboardItem) -> some View {
        let action = coordinator.effectiveClipboardReturnAction
        let hasSelection = selection(for: item) != nil
        Button {
            submit(.submitPrimary, item: item)
        } label: {
            Label(submitLabel(action, hasSelection: hasSelection), systemImage: "return")
        }

        if coordinator.canPasteClipboard {
            Button {
                submit(.submitAlternate, item: item)
            } label: {
                Label(submitLabel(action.alternate, hasSelection: hasSelection),
                      systemImage: action.alternate == .paste ? "doc.on.clipboard" : ClipboardGlyph.copy)
            }
        } else if !coordinator.permissions.accessibility {
            authorizePasteButton
        }

        Button {
            pinToScreen(item)
        } label: {
            Label(L10n.Common.pinToScreen, systemImage: ClipboardGlyph.pinToScreen)
        }
    }

    private func submitLabel(_ action: ClipboardReturnAction, hasSelection: Bool) -> String {
        if hasSelection { return action == .copy ? L10n.Clipboard.copySelection : L10n.Clipboard.pasteSelection }
        return action == .copy ? L10n.Clipboard.copyAndClose : action.title
    }

    @ViewBuilder
    private func rowContextMenu(for item: ClipboardItem, trait: ClipboardTextTrait, needsReader: Bool) -> some View {
        transferActions(for: item)
        Button {
            copyInPanel(item)
        } label: {
            Label(L10n.Clipboard.copyAndKeepOpen, systemImage: ClipboardGlyph.copy)
        }

        if item.canSubmitText {
            Button {
                submit(.submitPlainText, item: item)
            } label: {
                Label(L10n.Clipboard.plainText(coordinator.effectiveClipboardReturnAction), systemImage: "doc.plaintext")
            }
        }

        Divider()

        let isExpanded = currentActiveItem?.id == item.id && detailRequested
        Button {
            activateRow(item)
        } label: {
            Label(isExpanded ? L10n.Clipboard.collapse : L10n.Clipboard.expand,
                  systemImage: isExpanded ? "chevron.up" : "chevron.down")
        }

        Button {
            openQuickLook(for: item)
        } label: {
            Label(needsReader ? L10n.Clipboard.previewFullText : L10n.Clipboard.quickLook, systemImage: "eye")
        }

        Button {
            coordinator.store.enqueueTogglePin(id: item.id)
        } label: {
            Label(item.isPinned ? L10n.Clipboard.unpin : L10n.Clipboard.pin, systemImage: item.isPinned ? "pin.slash" : ClipboardGlyph.pinToTop)
        }

        if item.kind == .link {
            Divider()
            Button {
                openLink(item)
            } label: {
                Label(L10n.Clipboard.openInBrowser, systemImage: "arrow.up.right")
            }
        } else if item.kind == .image {
            Divider()
            Button {
                coordinator.revealClipboardItemInFinder(item)
            } label: {
                Label(L10n.Clipboard.showImageInFinder, systemImage: "folder")
            }
            Button {
                coordinator.saveClipboardImage(item)
            } label: {
                Label(L10n.Common.savePNG, systemImage: "square.and.arrow.down")
            }
        } else {
            switch trait {
            case .email(let email):
                let addr = email.lowercased().hasPrefix("mailto:") ? email : "mailto:\(email)"
                if let url = URL(string: addr) {
                    Divider()
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label(L10n.Clipboard.sendEmail, systemImage: "envelope")
                    }
                }
            case .phone(let phone):
                let digits = phone.filter { $0.isNumber || $0 == "+" }
                if let url = URL(string: "tel:\(digits)") {
                    Divider()
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label(L10n.Clipboard.makeCall, systemImage: "phone")
                    }
                }
            case .filePath:
                Divider()
                Button {
                    coordinator.revealClipboardItemInFinder(item)
                } label: {
                    Label(L10n.Common.showInFinder, systemImage: "folder")
                }
            case .color, .code, .plain:
                EmptyView()
            }
        }

        if let app = ClipboardSourceApp(sourceOf: item) {
            Divider()
            exclusionButton(for: app)
        }

        Divider()
        Button(role: .destructive) {
            deleteItem(item)
        } label: {
            Label(L10n.Common.delete, systemImage: "trash")
        }
    }

    private func exclusionButton(for app: ClipboardSourceApp) -> some View {
        let excluding = !coordinator.settings.excludesClipboardApp(app.bundleID)
        return Button {
            guard panelState.isPresented else { return }
            searchCommands.cancel()
            panelState.focusList()
            panelState.confirmation = .exclusion(ClipboardExclusionRequest(app: app, excluding: excluding))
        } label: {
            Label(L10n.Exclusions.menu(app.name, excluding: excluding),
                  systemImage: excluding ? "minus.circle" : "plus.circle")
        }
    }

    private func confirmExclusion(_ request: ClipboardExclusionRequest) {
        guard panelState.isPresented, case .exclusion(let current) = panelState.confirmation,
              current.id == request.id else { return }
        panelState.confirmation = nil
        request.apply(to: coordinator.monitor)
        let message = L10n.Exclusions.feedback(request.app.name, excluded: request.excluding)
        if coordinator.pendingDeletion != nil {
            coordinator.showHUD(message)
        } else {
            showInlineToast(message)
        }
    }

    // MARK: - Empty States

    @ViewBuilder
    private func emptyStateView(theme: ClipboardGlassTheme) -> some View {
        let hasQuery = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let otherMatches = selectedKind != nil && history.totalMatchCount > 0
        let title = if searchFailed { L10n.Clipboard.searchFailed }
            else if hasQuery { L10n.Clipboard.noMatches }
            else if let selectedKind, otherMatches { L10n.Clipboard.emptyState(for: selectedKind) }
            else { L10n.Clipboard.emptyHistory }

        VStack(spacing: 12) {
            Image(systemName: hasQuery ? "magnifyingglass" : selectedKind?.systemImage ?? "clipboard")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(theme.tertiaryText)
                .accessibilityHidden(true)
            Text(title)
                .font(ClipboardType.body(.medium))
                .foregroundStyle(theme.secondaryText)
            if searchFailed {
                MinimalButton(title: L10n.Common.retry, theme: theme) {
                    refreshFilteredItems(resetSelection: true)
                }
            } else if otherMatches {
                MinimalButton(title: L10n.Clipboard.showAll(history.totalMatchCount), style: .subtle, theme: theme) {
                    setSelectedKind(nil)
                }
            } else if hasQuery {
                MinimalButton(title: L10n.Clipboard.clearSearch, style: .subtle, theme: theme, action: clearSearch)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Panel options

    private var authorizePasteButton: some View {
        Button {
            onDismiss()
            coordinator.openSettings(tab: .permissions)
        } label: {
            Label(L10n.Clipboard.allowPaste, systemImage: "lock.open")
        }
    }

    private func optionsMenu(theme: ClipboardGlassTheme) -> some View {
        MinimalMenuButton(
            systemImage: "ellipsis.circle",
            accessibilityTitle: L10n.Clipboard.moreOptions,
            size: 28,
            iconSize: 16,
            theme: theme
        ) {
            if !hasStaleResults, let item = currentActiveItem {
                transferActions(for: item)
                Divider()
            }
            Button {
                coordinator.startRegionCapture(from: .menu)
            } label: {
                Label(L10n.Clipboard.captureArea, systemImage: "viewfinder")
            }

            Button {
                showShortcuts()
            } label: {
                Label(L10n.Common.keyboardShortcuts, systemImage: "keyboard")
            }

            Divider()

            Menu {
                ForEach(ClipboardReturnAction.allCases) { action in
                    let title = action == .paste && !coordinator.permissions.accessibility
                        ? L10n.Clipboard.requiresPermission(action.title) : action.title
                    Button {
                        coordinator.settings.clipboardReturnAction = action
                    } label: {
                        if coordinator.settings.clipboardReturnAction == action {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
                if !coordinator.permissions.accessibility {
                    Divider()
                    authorizePasteButton
                }
            } label: {
                Label(L10n.Common.defaultAction, systemImage: "return")
            }

            Toggle(L10n.Clipboard.doubleClickSubmits, isOn: Binding(
                get: { coordinator.settings.clipboardDoubleClickSubmits },
                set: { coordinator.settings.clipboardDoubleClickSubmits = $0 }
            ))

            Menu {
                ForEach(ClipboardPanelPlacement.allCases) { placement in
                    Button {
                        coordinator.settings.clipboardPanelPlacement = placement
                    } label: {
                        if coordinator.settings.clipboardPanelPlacement == placement {
                            Label(placement.title, systemImage: "checkmark")
                        } else {
                            Text(placement.title)
                        }
                    }
                }
            } label: {
                Label(L10n.Common.panelPlacement, systemImage: "macwindow")
            }

            Button {
                onDismiss()
                coordinator.openSettings()
            } label: {
                Label(L10n.Common.settings, systemImage: "gearshape")
            }

            Divider()

            Button(role: .destructive, action: requestClear) {
                Label {
                    Text(L10n.Clipboard.clearUnpinned)
                } icon: {
                    Image(systemName: "trash").symbolRenderingMode(.palette).foregroundStyle(.red)
                }
            }
            .disabled(!canClearUnpinned)
        }
    }

    private var canClearUnpinned: Bool {
        coordinator.store.items.count > coordinator.store.pinnedCount &&
            coordinator.pendingRemovalCount == 0 && !coordinator.isUndoingDeletion
    }

    private func requestClear() {
        guard panelState.isPresented, canClearUnpinned else { return }
        searchCommands.cancel()
        panelState.focusList()
        panelState.confirmation = .clearUnpinned(coordinator.store.unpinnedIDsForClear())
    }

    private func confirmClear() {
        guard panelState.isPresented, case .clearUnpinned(let ids) = panelState.confirmation else { return }
        panelState.confirmation = nil
        selectionToRestore = currentActiveItem.flatMap { ids.contains($0.id) ? $0.id : nil }
        if selectionToRestore != nil { resetInteraction() }
        clearInlineToast()
        coordinator.clearUnpinnedClipboardItems(among: ids)
    }

    /// Keep undo within the header so it never covers the last visible item.
    @ViewBuilder
    private func feedback(theme: ClipboardGlassTheme) -> some View {
        let pending = coordinator.pendingDeletion
        if let message = pending?.message ?? inlineToastMessage {
            HStack(spacing: 8) {
                Text(message)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(theme.secondaryText)
                    .help(message)
                if pending != nil {
                    Button(action: undoDeletion) {
                        Text(L10n.Clipboard.undo)
                            .fontWeight(.medium)
                            .fixedSize()
                            .padding(.horizontal, 3)
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .disabled(!coordinator.canUndoClipboardDeletion)
                }
            }
            .font(ClipboardType.callout())
            .frame(maxWidth: 220, alignment: .trailing)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
            .transition(.opacity)
        }
    }

    // MARK: - Keyboard Command Dispatch

    private func handleKeyCommand(_ command: ClipboardPanelCommand) -> Bool {
        guard panelState.isPresented else { return false }
        if panelState.recognitionMode != nil {
            if command == .escape { panelState.recognitionMode = nil }
            return true
        }
        if let confirmation = panelState.confirmation {
            if command == .escape { panelState.confirmation = nil }
            // A destructive clear requires explicit activation of the Clear button.
            if command == .submitPrimary, case .exclusion(let request) = confirmation {
                confirmExclusion(request)
            }
            return true
        }
        if panelState.isShowingShortcutsHelp {
            if command == .escape || command == .toggleShortcutsHelp {
                panelState.isShowingShortcutsHelp = false
            }
            return true
        }

        if let reader = panelState.reader {
            guard currentActiveItem?.id == reader.item.id else { closeReader(); return true }
            switch command {
            case .escape where reader.isFormatting:
                reader.isFormatting = false
            case .escape where reader.isFinding:
                reader.endFind()
            case .escape, .toggleDetail, .toggleQuickLook:
                closeReader()
            case .focusSearch:
                reader.beginFind()
            case .selectInlineText:
                reader.editor?.selectAll(nil)
            case .copyInlineText, .submitPrimary, .submitAlternate, .submitPlainText:
                transferReaderText(reader, command)
            case .moveUp: reader.editor?.scrollLineUp(nil)
            case .moveDown: reader.editor?.scrollLineDown(nil)
            case .jumpTop: reader.editor?.scrollToBeginningOfDocument(nil)
            case .jumpBottom: reader.editor?.scrollToEndOfDocument(nil)
            case .pinToScreen: pinToScreen(reader.item)
            default: break
            }
            return true
        }

        if panelState.isShowingQuickLook {
            switch command {
            case .escape, .toggleDetail, .toggleQuickLook:
                panelState.preview = nil
                return true
            case .selectInlineText, .copyInlineText:
                return false
            case .moveUp, .moveDown, .submitPrimary, .submitAlternate, .submitPlainText, .pinToScreen:
                break
            default:
                return true
            }
        }

        // A command typed immediately after a query bypasses the debounce.
        // Wait for those exact results. Never defer destructive actions or mouse targets.
        if hasStaleResults {
            switch searchCommands.whileSearching(command, context: searchContext, failed: searchFailed) {
            case .refresh:
                refreshFilteredItems(resetSelection: true)
                return true
            case .handleNow:
                break
            case .ignore:
                return true
            }
        }

        switch command {
        case .escape:
            if textSelection != nil { textSelection = nil }
            else if !searchQuery.isEmpty { clearSearch() }
            else if detailRequested { detailRequested = false }
            else { onDismiss() }
        case .moveUp, .moveDown:
            moveSelection(delta: command == .moveUp ? -1 : 1)
        case .jumpTop, .jumpBottom:
            let atEnd = command == .jumpBottom
            if let id = atEnd ? history.ids.last : history.ids.first {
                history.showBoundaryPage(atEnd: atEnd)
                selectRow(id)
                keyboardScrollTick &+= 1
            }
        case .submitPrimary, .submitAlternate, .submitPlainText:
            if let item = currentActiveItem { submit(command, item: item) }
        case .submitDoubleClick(let id):
            guard coordinator.settings.clipboardDoubleClickSubmits,
                  let item = currentActiveItem, item.id == id else { return true }
            submit(.submitPrimary, item: item)
        case .nextTab, .previousTab:
            cycleFilterTab(delta: command == .nextTab ? 1 : -1)
        case .selectQuickSlot(let slot):
            guard let id = history.id(forQuickSlot: slot), let item = displayedItem(id: id) else { return false }
            coordinator.performClipboardReturnAction(item)
        case .deleteSelected:
            guard let item = currentActiveItem else { return false }
            deleteItem(item)
        case .undo:
            guard coordinator.canUndoClipboardDeletion else { return false }
            undoDeletion()
        case .toggleDetail:
            guard let item = currentActiveItem else { return true }
            activateRow(item)
        case .toggleQuickLook:
            if let item = currentActiveItem { openQuickLook(for: item) }
        case .pinToScreen:
            if let item = currentActiveItem { pinToScreen(item) }
        case .selectInlineText:
            guard !panelState.isSearchFocused, let source = activeInlineText else { return false }
            selectRow(source.id)
            textSelection = source.entireSelection
        case .copyInlineText:
            guard !panelState.isSearchFocused, activeInlineText != nil, let item = currentActiveItem else { return false }
            copyInPanel(item)
        case .toggleShortcutsHelp:
            showShortcuts()
        case .focusSearch:
            panelState.focusSearch(selectAll: true)
        }
        return true
    }

    // MARK: - In-place preview and text selection

    private var activeInlineText: ClipboardInlineText? {
        guard let item = currentActiveItem else { return nil }
        return rowModel(for: item, trait: rowCache.traits(for: item).value).inlineText(in: rowWidth)
    }

    private func resetInteraction(collapseDetail: Bool = true) {
        panelState.recognitionMode = nil
        panelState.clickedRowID = nil
        if collapseDetail { detailRequested = false }
        textSelection = nil
    }

    private func selection(for item: ClipboardItem) -> ClipboardInlineText.Selection? {
        guard item.id == selectedItemID, textSelection?.source.id == item.id else { return nil }
        return textSelection
    }

    private func activateRow(_ item: ClipboardItem) {
        guard !hasStaleResults else { return }
        let same = selectedItemID == item.id
        selectRow(item.id)
        detailRequested = !same || !detailRequested
        if detailRequested { keyboardScrollTick &+= 1 }
    }

    private func clickRow(_ item: ClipboardItem) {
        guard !hasStaleResults, selection(for: item) == nil else { return }
        activateRow(item)
        if coordinator.settings.clipboardDoubleClickSubmits {
            panelState.clickedRowID = item.id
        }
    }

    private func copyInPanel(_ item: ClipboardItem, readerSelection: ClipboardInlineText.Selection? = nil) {
        guard !hasStaleResults else { return }
        let presentation = panelState.presentationToken
        coordinator.copyInPanel(item, selection: readerSelection ?? selection(for: item)) { success in
            guard panelState.isPresented, panelState.presentationToken == presentation else { return }
            showInlineToast(success ? L10n.Common.copied : L10n.Feedback.transferFailed)
        }
    }

    private func submit(
        _ command: ClipboardPanelCommand, item: ClipboardItem, readerSelection: ClipboardInlineText.Selection? = nil
    ) {
        let selection = readerSelection ?? selection(for: item)
        if command == .submitPlainText {
            guard item.canSubmitText else { return }
            coordinator.performClipboardPlainTextAction(item, selection: selection)
        } else {
            coordinator.performClipboardReturnAction(item, alternate: command == .submitAlternate, selection: selection)
        }
    }

    private func openQuickLook(for item: ClipboardItem) {
        guard panelState.isPresented, !hasStaleResults, let item = displayedItem(id: item.id) else { return }
        let trait = rowCache.traits(for: item).value
        let longText = rowModel(for: item, trait: trait).needsReader(in: rowWidth)
        let restoreSearch = panelState.isSearchFocused
        if selectedItemID != item.id { detailRequested = false }
        selectRow(item.id)
        panelState.clickedRowID = nil
        textSelection = nil
        panelState.isShowingShortcutsHelp = false
        if longText {
            clearInlineToast()
            panelState.preview = .reader(ClipboardReaderState(
                item: item, isCode: trait == .code, query: history.query,
                startLocation: history.query.isEmpty ? readerPositions[item.id] : nil,
                restoreSearch: restoreSearch
            ))
        } else {
            panelState.preview = .quickLook
        }
    }

    private func closeReader() {
        guard let reader = panelState.reader else { return }
        if let editor = reader.editor { readerPositions[reader.item.id] = editor.readingPosition }
        panelState.preview = nil
        if reader.restoreSearch {
            Task { @MainActor in
                guard panelState.isPresented, panelState.preview == nil else { return }
                panelState.focusSearch()
            }
        }
    }

    private func transferReaderText(_ reader: ClipboardReaderState, _ command: ClipboardPanelCommand) {
        guard panelState.reader === reader, currentActiveItem?.id == reader.item.id else { return }
        var selection: ClipboardInlineText.Selection?
        if let range = reader.editor?.selectedRange(), range.length > 0 {
            guard let selected = ClipboardInlineText(completeItem: reader.item)?.selection(range) else {
                showInlineToast(L10n.Feedback.transferFailed)
                return
            }
            selection = selected
        }
        if command == .copyInlineText {
            copyInPanel(reader.item, readerSelection: selection)
        } else {
            submit(command, item: reader.item, readerSelection: selection)
        }
    }

    private func showShortcuts() {
        searchCommands.cancel()
        panelState.focusList()
        textSelection = nil
        panelState.preview = nil
        panelState.isShowingShortcutsHelp = true
    }

    private func selectRow(_ id: UUID) {
        searchCommands.cancel()
        selectionToRestore = nil
        panelState.focusList()
        if selectedItemID != id { selectedItemID = id }
    }

    private func deleteItem(_ item: ClipboardItem) {
        guard !hasStaleResults else { return }
        panelState.focusList()
        let active = currentActiveItem?.id
        if !coordinator.canUndoClipboardDeletion || coordinator.pendingDeletion?.isClear == true {
            selectionToRestore = nil
        }
        if active == item.id {
            resetInteraction()
            selectionToRestore = selectionToRestore ?? item.id
            selectedItemID = history.selection(afterDeleting: item.id, selected: active)
            if let selectedItemID { history.reveal(selectedItemID) }
            keyboardScrollTick &+= 1
        }
        clearInlineToast()
        coordinator.deleteClipboardItem(item)
    }

    private func undoDeletion() {
        searchCommands.cancel()
        coordinator.undoLastClipboardDeletion()
    }

    private func pinToScreen(_ item: ClipboardItem) {
        guard !hasStaleResults else { return }
        let presentation = panelState.presentationToken
        coordinator.pinClipboardItem(item) { success, message in
            guard panelState.isPresented, panelState.presentationToken == presentation else { return }
            if success { onDismiss() }
            else { showInlineToast(message) }
        }
    }

    private var currentActiveItem: ClipboardItem? {
        selectedItemID.flatMap { displayedItem(id: $0) } ?? history.ids.first.flatMap { displayedItem(id: $0) }
    }

    private func displayedItem(id: UUID) -> ClipboardItem? {
        guard let location = history.locations[id] else { return nil }
        if let summary = summaryPages.summary(id: id, revision: coordinator.store.revision) { return summary }
        let items = coordinator.store.items
        if items.indices.contains(location.source), items[location.source].id == id {
            return items[location.source]
        }
        // The store can change before SwiftUI delivers onChange or an async search completes.
        return items.first { $0.id == id }
    }

    private func cycleFilterTab(delta: Int) {
        let tabs: [ClipboardContentKind?] = [nil] + ClipboardContentKind.allCases.map { Optional($0) }
        guard let currentIndex = tabs.firstIndex(of: selectedKind) else { return }
        let nextIndex = (currentIndex + delta + tabs.count) % tabs.count
        setSelectedKind(tabs[nextIndex])
    }

    private func openLink(_ item: ClipboardItem) {
        let presentation = panelState.presentationToken
        Task { @MainActor in
            let text = await coordinator.store.loadText(for: item)
            guard panelState.isPresented, panelState.presentationToken == presentation else { return }
            guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let url = ClipboardDetailPane.openableURL(from: raw) else {
                showInlineToast(L10n.Clipboard.cannotReadLink)
                return
            }
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Inline Toast

    private func showInlineToast(_ message: String) {
        inlineToastTask?.cancel()
        if reduceMotion {
            inlineToastMessage = message
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                inlineToastMessage = message
            }
        }
        inlineToastTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2000))
            guard !Task.isCancelled else { return }
            clearInlineToast()
        }
    }

    private func clearInlineToast() {
        inlineToastTask?.cancel()
        inlineToastTask = nil
        if reduceMotion {
            inlineToastMessage = nil
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                inlineToastMessage = nil
            }
        }
    }

    // MARK: - Data & Search

    private var searchContext: ClipboardSearchCommands.Context {
        .init(query: searchQuery, kind: selectedKind, presentation: panelState.presentationToken,
              revision: coordinator.store.revision)
    }

    private var hasStaleResults: Bool {
        searchFailed || history.query != searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) ||
            history.kind != selectedKind
    }

    private func refreshFilteredItems(resetSelection: Bool, debounce: Bool = false) {
        panelState.cancelSearch()
        searchFailed = false
        searchCommands.invalidateIfChanged(searchContext)
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let revision = query.isEmpty ? coordinator.store.orderRevision : coordinator.store.revision
        let reset = resetSelection || history.query != query || history.kind != selectedKind
        if reset { resetInteraction(collapseDetail: false) }
        if history.query == query, history.revision == revision {
            if history.kind != selectedKind || !Calendar.current.isDate(referenceDate, inSameDayAs: history.startOfToday) {
                applyMatches(history.matches, query: query, resetSelection: reset)
            } else if reset {
                history.showBoundaryPage(atEnd: false)
                selectedItemID = history.ids.first
                keyboardScrollTick &+= 1
            }
            completePendingSearchCommand()
            return
        }
        guard !query.isEmpty else {
            applyMatches(nil, query: query, resetSelection: reset)
            completePendingSearchCommand()
            return
        }

        let presentation = panelState.presentationToken
        let kind = selectedKind
        let shouldDebounce = debounce && !searchCommands.hasPending
        panelState.searchTask = Task { @MainActor in
            defer {
                if !Task.isCancelled { panelState.searchTask = nil }
            }
            do {
                if shouldDebounce { try await Task.sleep(for: .milliseconds(75)) }
                try Task.checkCancellation()
                let ids = try await coordinator.store.searchIDs(query: query)
                guard !Task.isCancelled, panelState.isPresented,
                      presentation == panelState.presentationToken, kind == selectedKind,
                      revision == coordinator.store.revision,
                      query == searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                applyMatches(Set(ids), query: query, resetSelection: reset)
                completePendingSearchCommand()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, panelState.isPresented,
                      presentation == panelState.presentationToken,
                      revision == coordinator.store.revision else { return }
                searchCommands.cancel()
                searchFailed = true
            }
        }
    }

    private func completePendingSearchCommand() {
        guard searchCommands.hasPending else { return }
        let ready = panelState.isPresented && !hasStaleResults && currentActiveItem != nil
        if let command = searchCommands.take(for: searchContext, canSubmit: ready) {
            _ = handleKeyCommand(command)
        }
    }

    private func applyMatches(_ matches: Set<UUID>?, query: String, resetSelection: Bool) {
        var index = ClipboardHistoryIndex(
            items: coordinator.store.items,
            revision: query.isEmpty ? coordinator.store.orderRevision : coordinator.store.revision,
            query: query,
            matches: matches,
            kind: selectedKind,
            now: referenceDate,
            retaining: resetSelection ? 0..<0 : history.loadedRange
        )
        if !resetSelection, let selectedItemID, index.locations[selectedItemID] != nil {
            let previousRange = index.loadedRange
            index.reveal(selectedItemID)
            if previousRange != index.loadedRange ||
                history.locations[selectedItemID]?.display != index.locations[selectedItemID]?.display {
                keyboardScrollTick &+= 1
            }
        } else {
            index.showBoundaryPage(atEnd: false)
            selectedItemID = index.ids.first
            keyboardScrollTick &+= 1
        }
        history = index
        if index.ids.isEmpty { panelState.preview = nil }
    }

    private func rowModel(
        for item: ClipboardItem,
        trait: ClipboardTextTrait
    ) -> ClipboardRowModel {
        let query = history.query
        let slot = history.quickSlot(for: item.id)
        let relativeTime = L10n.historyTime(
            item.updatedAt,
            relativeTo: referenceDate,
            startOfToday: history.startOfToday,
            startOfYesterday: history.startOfYesterday
        )
        return rowCache.model(
            for: item,
            query: query,
            revision: coordinator.store.revision,
            trait: trait,
            slot: slot,
            relativeTime: relativeTime
        ) {
            let snippet = query.isEmpty ? nil : searchMatchSnippet(for: item, query: query)
            let title = snippet?.text ?? rowDisplayTitle(for: item)
            let inline = ClipboardInlineText(item: item, title: title, trait: trait)
            let appMatches = ClipboardSearchHighlighter.matchRanges(of: query, in: item.sourceAppName ?? "")
            let needsMatch = !query.isEmpty && item.kind != .link && snippet == nil && (appMatches.isEmpty || item.kind == .image) &&
                (item.isTextContentTruncated || item.isOCRTextTruncated)
            return ClipboardRowModel(
                id: item.id,
                isPinned: item.isPinned,
                kind: item.kind,
                title: title,
                titleMatchRanges: snippet?.matchRanges ?? [],
                source: item.sourceAppName ?? "",
                sourceMatchRanges: appMatches,
                time: relativeTime,
                timeWidth: ClipboardRowLayout.timeWidth(for: relativeTime),
                inlineText: inline,
                requiredWidth: ClipboardRowLayout.requiredWidth(inline, trait: trait),
                summary: ClipboardTextSummary(item: item, trait: trait),
                lookup: needsMatch ? .init(id: item.id, query: query, revision: coordinator.store.revision) : nil,
                image: coordinator.store.imageURL(for: item).map {
                    ClipboardRowImage(url: $0, width: item.imageWidth, height: item.imageHeight)
                },
                trait: trait,
                quickSlotIndex: slot,
                accessibilitySummary: makeAccessibilitySummary(item: item, title: title, relativeTime: relativeTime)
            )
        }
    }

    private func releaseTransientViewState() {
        panelState.cancelSearch()
        clearInlineToast()
        panelState.onKeyCommand = nil
        history = ClipboardHistoryIndex()
        summaryPages.removeAll()
        rowCache.removeModels()
    }

    private func moveSelection(delta: Int) {
        guard !history.ids.isEmpty else { return }
        selectionToRestore = nil
        panelState.focusList()
        guard let currentID = selectedItemID ?? history.ids.first,
              let idx = history.locations[currentID]?.display else {
            selectedItemID = history.ids.first
            keyboardScrollTick &+= 1
            return
        }
        let nextIdx = max(0, min(history.ids.count - 1, idx + delta))
        let nextID = history.ids[nextIdx]
        if !history.loadedRange.contains(nextIdx) { history.reveal(nextID) }
        if selectedItemID != nextID {
            selectedItemID = nextID
        }
        keyboardScrollTick &+= 1
    }

    private func rowDisplayTitle(for item: ClipboardItem) -> String {
        if item.kind == .link, let text = item.textContent {
            // Show the scheme and path, but keep credentials and query parameters out of the list.
            return String(item.menuDetailText(text, truncated: item.isTextContentTruncated).prefix(160))
        }
        return item.previewTitle
    }

    private func searchMatchSnippet(for item: ClipboardItem, query: String) -> ClipboardSearchSnippet? {
        if item.kind == .link {
            // A query can match a hidden parameter. Only reveal the raw link in the expanded body.
            return ClipboardSearchHighlighter.snippet(in: rowDisplayTitle(for: item), query: query, leadingContext: 5)
        }
        if let text = item.textContent,
           let snippet = ClipboardSearchHighlighter.snippet(in: text, query: query, leadingContext: 5) {
            return snippet
        }
        func recognitionLine(_ content: String) -> ClipboardSearchSnippet? {
            ClipboardSearchHighlighter.snippet(
                in: content, query: query, leadingContext: 16, preserveFormatting: true
            )?.matchingLine
        }
        if let hit = item.ocrText.flatMap(recognitionLine) { return hit }
        return item.detectedQRCodes.lazy.compactMap(recognitionLine).first
    }

    private func makeAccessibilitySummary(
        item: ClipboardItem,
        title: String,
        relativeTime: String
    ) -> String {
        let source: String
        if let app = item.sourceAppName, !app.isEmpty {
            source = L10n.Clipboard.kindFrom(item.kind.displayName, app: app)
        } else {
            source = item.kind.displayName
        }
        return item.isPinned
            ? L10n.Clipboard.pinnedRowSummary(source, time: relativeTime, title: title)
            : L10n.Clipboard.rowSummary(source, time: relativeTime, title: title)
    }

    private static func formatRelativeTime(_ date: Date, relativeTo now: Date) -> String {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-86_400)
        return L10n.historyTime(
            date,
            relativeTo: now,
            startOfToday: startOfToday,
            startOfYesterday: startOfYesterday
        )
    }
}

/// Keep row work inside the child body. SwiftUI can inspect the IDs of all lazy-stack
/// children without computing titles, text traits or highlighted snippets for them.
private struct ClipboardLazyRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}
