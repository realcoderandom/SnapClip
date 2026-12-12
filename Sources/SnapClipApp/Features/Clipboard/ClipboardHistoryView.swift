import AppKit
import SnapClipCore
import SwiftUI

struct ClipboardHistoryView: View {
    static let defaultPanelSize = NSSize(width: 800, height: 560)
    static let panelCornerRadius: CGFloat = 18

    let coordinator: AppCoordinator
    let panelState: ClipboardPanelState
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterTabNamespace

    private var searchQuery: String { panelState.searchQuery }
    @State private var selectedKind: ClipboardContentKind? = nil
    @State private var selectedItemID: UUID?
    @State private var history = ClipboardHistoryIndex()
    @State private var summaryPages = ClipboardSummaryPages()
    @State private var rowCache = ClipboardRowCache()
    @State private var keyboardScrollTick: Int = 0
    @State private var prependAnchor: UUID?
    @State private var referenceDate = Date()
    @State private var inlineToastMessage: String?
    @State private var inlineToastTask: Task<Void, Never>?
    @State private var searchFailed = false
    @State private var pendingSubmit: PendingSubmit?

    private struct PendingSubmit {
        let command: ClipboardPanelCommand
        let query: String
        let kind: ClipboardContentKind?
        let presentation: Int
        let revision: Int
        let deadline: ContinuousClock.Instant
    }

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
            contentSplit(activeItem: activeItem, activeID: activeID, activeTrait: activeTrait, theme: theme)
                .allowsHitTesting(!hasStaleResults || searchFailed)
            hairlineHorizontal(theme: theme)
            footerBar(item: activeItem, theme: theme)
        }
        .disabled(panelState.isShowingQuickLook || panelState.isShowingShortcutsHelp)
        .frame(
            minWidth: ClipboardPanelController.minPanelSize.width,
            minHeight: ClipboardPanelController.minPanelSize.height
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            shape.fill(theme.windowTintGradient)
        }
        .overlay {
            if panelState.isShowingQuickLook, let item = activeItem {
                ClipboardQuickLookOverlay(
                    item: item,
                    trait: activeTrait,
                    imageURL: coordinator.store.imageURL(for: item),
                    relativeTime: Self.formatRelativeTime(item.updatedAt, relativeTo: referenceDate),
                    coordinator: coordinator,
                    theme: theme,
                    onClose: {
                        panelState.isShowingQuickLook = false
                    }
                )
                .transition(.opacity)
            } else if panelState.isShowingShortcutsHelp {
                ClipboardShortcutsOverlay(
                    returnAction: coordinator.effectiveClipboardReturnAction,
                    canPaste: coordinator.canPasteClipboard,
                    canSubmitText: activeItem?.canSubmitText == true,
                    theme: theme,
                    onClose: {
                        panelState.isShowingShortcutsHelp = false
                    }
                )
                .transition(.opacity)
            }
        }
        .clipShape(shape)
        .overlay {
            ZStack {
                shape
                    .inset(by: 0.5)
                    .strokeBorder(theme.innerHighlightGradient, lineWidth: 0.75)
                shape
                    .strokeBorder(theme.outerBorder, lineWidth: 1)
            }
            .allowsHitTesting(false)
        }
        .onChange(of: panelState.presentationToken, initial: true) { _, _ in
            guard panelState.isPresented else { return }
            referenceDate = Date()
            pendingSubmit = nil
            panelState.onKeyCommand = { command in
                handleKeyCommand(command)
            }
            selectedKind = nil
            selectionToRestore = nil
            refreshFilteredItems(resetSelection: true)
            panelState.focusSearch()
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
                pendingSubmit = nil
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
            showInlineToast("已恢复")
        }
    }

    // MARK: - Structural Hairlines

    private func hairlineHorizontal(theme: ClipboardGlassTheme) -> some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(height: 0.5)
    }

    private func hairlineVertical(theme: ClipboardGlassTheme) -> some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(width: 0.5)
    }

    // MARK: - Top Header

    private func topHeaderArea(theme: ClipboardGlassTheme) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(panelState.isSearchFocused ? theme.secondaryText : theme.tertiaryText)
                .font(.system(size: 15))
                .accessibilityHidden(true)

            ClipboardSearchField(state: panelState)
                .frame(maxWidth: .infinity)
                .frame(height: 20)

            if panelState.searchTask != nil, !history.ids.isEmpty {
                ProgressView().controlSize(.small)
            }
            if !searchQuery.isEmpty {
                MinimalIconButton(
                    systemImage: "xmark.circle.fill", accessibilityTitle: "清除搜索 (Esc)",
                    size: 22, iconSize: 13, theme: theme, action: clearSearch
                )
            }

            HStack(spacing: 2) {
                filterTab(title: "全部", count: history.totalMatchCount, kind: nil, theme: theme)
                ForEach(ClipboardContentKind.allCases, id: \.self) { kind in
                    filterTab(
                        title: kind.displayName,
                        count: history.kindCounts[kind] ?? 0,
                        kind: kind,
                        theme: theme
                    )
                }
            }
            .padding(2)
            .background(theme.subtleSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .fixedSize()

            optionsMenu(theme: theme)
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .frame(height: 52)
        .background(theme.headerWash)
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
        if reduceMotion {
            selectedKind = kind
        } else {
            withAnimation(.snappy(duration: 0.18, extraBounce: 0)) {
                selectedKind = kind
            }
        }
    }

    // MARK: - Split Content

    private func contentSplit(
        activeItem: ClipboardItem?,
        activeID: UUID?,
        activeTrait: ClipboardTextTrait,
        theme: ClipboardGlassTheme
    ) -> some View {
        GeometryReader { geometry in
            let listWidth = min(max((geometry.size.width * 0.40).rounded(), 276), 368)

            HStack(spacing: 0) {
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
                            LazyVStack(alignment: .leading, spacing: 2) {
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
                                                historyRow(item, section: group.section, activeID: activeID, theme: theme)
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
                            .padding(.horizontal, 8)
                            .padding(.top, 4)
                            .padding(.bottom, 12)
                        }
                        .frame(width: listWidth)
                        .background(theme.listSurface)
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

                    hairlineVertical(theme: theme)

                    if let item = activeItem {
                        ClipboardDetailPane(
                            item: item,
                            trait: activeTrait,
                            imageURL: coordinator.store.imageURL(for: item),
                            query: history.query,
                            coordinator: coordinator,
                            theme: theme,
                            onOpenQuickLook: openQuickLook,
                            onShowToast: showInlineToast,
                            onDelete: { deleteItem(item) }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.detailSurface)
                        .task(id: item.id) {
                            await rowCache.traits(for: item).verifyPath(presentation: panelState.presentationToken)
                        }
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
        section: ClipboardRowSection,
        activeID: UUID?,
        theme: ClipboardGlassTheme
    ) -> some View {
        let traits = rowCache.traits(for: item)
        let row = rowModel(for: item, section: section, trait: traits.value)
        return ClipboardRowView(
            row: row,
            isSelected: row.id == activeID,
            theme: theme,
            loadMatch: { query in await coordinator.store.loadMatchSnippet(for: item, query: query) },
            onSelect: { selectRow(item.id) },
            onSubmit: { coordinator.performClipboardReturnAction(item) },
            onDelete: { deleteItem(item) }
        )
        .equatable()
        .contextMenu { rowContextMenu(for: item, trait: traits.value) }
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
                Image(systemName: ClipboardGlyph.pinToTop)
            }
            Text(section.title)
            Spacer()
        }
        .font(ClipboardType.caption(.medium))
        .foregroundStyle(theme.secondaryText)
        .padding(.horizontal, 9)
        .padding(.top, 7)
        .padding(.bottom, 3)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func rowContextMenu(for item: ClipboardItem, trait: ClipboardTextTrait) -> some View {
        let returnAction = coordinator.effectiveClipboardReturnAction

        Button {
            coordinator.performClipboardReturnAction(item, alternate: false)
        } label: {
            Label(returnAction.title, systemImage: returnAction == .paste ? "arrow.turn.down.left" : "doc.on.doc")
        }

        if coordinator.canPasteClipboard {
            Button {
                coordinator.performClipboardReturnAction(item, alternate: true)
            } label: {
                Label(returnAction.alternate.title, systemImage: returnAction.alternate == .paste ? "arrow.turn.down.left" : "doc.on.doc")
            }
        } else if !coordinator.permissions.accessibility {
            authorizePasteButton
        }

        if item.canSubmitText {
            Button {
                coordinator.performClipboardPlainTextAction(item)
            } label: {
                Label("以纯文本\(returnAction.shortLabel)", systemImage: "doc.plaintext")
            }
        }

        Divider()

        Button {
            selectRow(item.id)
            openQuickLook()
        } label: {
            Label("快速预览", systemImage: "eye")
        }

        Button {
            pinToScreen(item)
        } label: {
            Label("贴到屏幕", systemImage: ClipboardGlyph.pinToScreen)
        }

        Button {
            coordinator.store.enqueueTogglePin(id: item.id)
        } label: {
            Label(item.isPinned ? "取消置顶" : "置顶", systemImage: item.isPinned ? "pin.slash" : ClipboardGlyph.pinToTop)
        }

        if item.kind == .link {
            Divider()
            Button {
                _ = openPrimaryTarget(for: item)
            } label: {
                Label("在浏览器中打开", systemImage: "arrow.up.right")
            }
        } else if item.kind == .image {
            Divider()
            Button {
                coordinator.revealClipboardItemInFinder(item)
            } label: {
                Label("在访达中显示原图", systemImage: "folder")
            }
            Button {
                coordinator.saveClipboardImage(item)
            } label: {
                Label("保存 PNG…", systemImage: "square.and.arrow.down")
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
                        Label("发送邮件", systemImage: "envelope")
                    }
                }
            case .phone(let phone):
                let digits = phone.filter { $0.isNumber || $0 == "+" }
                if let url = URL(string: "tel:\(digits)") {
                    Divider()
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label("拨打电话", systemImage: "phone")
                    }
                }
            case .filePath:
                Divider()
                Button {
                    coordinator.revealClipboardItemInFinder(item)
                } label: {
                    Label("在访达中显示", systemImage: "folder")
                }
            case .color, .code, .plain:
                EmptyView()
            }
        }

        Divider()

        Button(role: .destructive) {
            deleteItem(item)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    // MARK: - Empty States

    @ViewBuilder
    private func emptyStateView(theme: ClipboardGlassTheme) -> some View {
        let hasQuery = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let otherMatches = selectedKind != nil && history.totalMatchCount > 0
        let title = if searchFailed { "搜索失败" }
            else if hasQuery { "无匹配记录" }
            else if let selectedKind, otherMatches { "暂无\(selectedKind.displayName)记录" }
            else { "暂无剪贴板记录" }

        VStack(spacing: 12) {
            Image(systemName: hasQuery ? "magnifyingglass" : selectedKind?.systemImage ?? "clipboard")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(theme.tertiaryText)
                .accessibilityHidden(true)
            Text(title)
                .font(ClipboardType.body(.medium))
                .foregroundStyle(theme.secondaryText)
            if searchFailed {
                MinimalButton(title: "重试", theme: theme) {
                    refreshFilteredItems(resetSelection: true)
                }
            } else if otherMatches {
                MinimalButton(title: "查看全部 \(history.totalMatchCount) 条", style: .subtle, theme: theme) {
                    setSelectedKind(nil)
                }
            } else if hasQuery {
                MinimalButton(title: "清除搜索", style: .subtle, theme: theme, action: clearSearch)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Footer

    private var authorizePasteButton: some View {
        Button {
            onDismiss()
            coordinator.openSettings(tab: .permissions)
        } label: {
            Label("授权粘贴…", systemImage: "lock.open")
        }
    }

    private func optionsMenu(theme: ClipboardGlassTheme) -> some View {
        MinimalMenuButton(
            systemImage: "ellipsis.circle",
            accessibilityTitle: "更多选项",
            size: 26,
            iconSize: 14,
            theme: theme
        ) {
            Button {
                coordinator.startRegionCapture(afterMenuDismissal: true)
            } label: {
                Label("局部截屏", systemImage: "viewfinder")
            }

            Button {
                showShortcuts()
            } label: {
                Label("键盘快捷键", systemImage: "keyboard")
            }

            Divider()

            Menu {
                ForEach(ClipboardReturnAction.allCases) { action in
                    let title = action == .paste && !coordinator.permissions.accessibility
                        ? "\(action.title)（需授权）" : action.title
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
                Label("默认操作", systemImage: "return")
            }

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
                Label("弹出位置", systemImage: "macwindow")
            }

            Button {
                onDismiss()
                coordinator.openSettings()
            } label: {
                Label("设置…", systemImage: "gearshape")
            }
        }
    }

    private var editingQuery: Bool {
        panelState.isSearchFocused && !searchQuery.isEmpty
    }

    private func footerBar(item: ClipboardItem?, theme: ClipboardGlassTheme) -> some View {
        HStack(spacing: 10) {
            if let pending = coordinator.pendingDeletion {
                Text(pending.message)
                    .font(ClipboardType.callout())
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                Button(action: undoDeletion) {
                    HStack(spacing: 6) {
                        Text("撤销").font(ClipboardType.callout(.medium))
                        if !panelState.isSearchFocused {
                            KeycapLabel(key: "⌘Z", theme: theme)
                        }
                    }
                    .padding(.horizontal, 4)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            } else if let message = inlineToastMessage {
                Text(message)
                    .font(ClipboardType.callout())
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
            } else if item != nil, !searchFailed, !hasStaleResults {
                keyHint("↑↓", label: "选择", theme: theme)
                Button(action: openQuickLook) {
                    HStack(spacing: 5) {
                        Image(systemName: "eye")
                        Text("预览")
                        KeycapLabel(key: editingQuery ? "⌘Y" : "Space", theme: theme)
                    }
                    .font(ClipboardType.caption())
                    .foregroundStyle(theme.secondaryText)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if !searchQuery.isEmpty {
                keyHint("Esc", label: "清除搜索", theme: theme)
            }

            Spacer(minLength: 8)

            if let item, !searchFailed {
                HStack(spacing: 8) {
                    MinimalButton(
                        title: "贴到屏幕", systemImage: ClipboardGlyph.pinToScreen, theme: theme
                    ) { pinToScreen(item) }
                    ClipboardSubmitButton(item: item, coordinator: coordinator, theme: theme)
                }
                .fixedSize()
                .disabled(hasStaleResults)
                .opacity(hasStaleResults ? 0.5 : 1)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(theme.footerTint)
    }

    private func keyHint(_ key: String, label: String, theme: ClipboardGlassTheme) -> some View {
        HStack(spacing: 5) {
            KeycapLabel(key: key, theme: theme)
            Text(label)
                .font(ClipboardType.caption())
                .foregroundStyle(theme.tertiaryText)
        }
        .accessibilityHidden(true)
    }

    // MARK: - Keyboard Command Dispatch

    private func handleKeyCommand(_ command: ClipboardPanelCommand) -> Bool {
        guard panelState.isPresented else { return false }
        if panelState.isShowingShortcutsHelp {
            if command == .escape || command == .toggleShortcutsHelp {
                panelState.isShowingShortcutsHelp = false
            }
            return true
        }

        if panelState.isShowingQuickLook {
            switch command {
            case .escape, .toggleQuickLook, .spaceQuickLook:
                panelState.isShowingQuickLook = false
                return true
            case .moveUp, .moveDown, .submitPrimary, .submitAlternate, .submitPlainText:
                break
            default:
                return true
            }
        }

        // Text editing owns these keys even when an old list is visible under a pending query.
        if panelState.isSearchFocused && (command == .undo || command == .deleteSelected) {
            return false
        }
        if editingQuery && command == .spaceQuickLook { return false }

        // A fast Return bypasses the debounce, but must never act on the old result.
        if hasStaleResults {
            switch command {
            case .submitPrimary, .submitAlternate, .submitPlainText:
                guard pendingSubmit == nil, !searchFailed else { return true }
                pendingSubmit = PendingSubmit(
                    command: command, query: searchQuery, kind: selectedKind,
                    presentation: panelState.presentationToken, revision: coordinator.store.revision,
                    deadline: .now + .milliseconds(750)
                )
                refreshFilteredItems(resetSelection: true)
                return true
            case .escape, .focusSearch, .nextTab, .previousTab, .toggleShortcutsHelp, .undo:
                pendingSubmit = nil
            default:
                pendingSubmit = nil
                return true
            }
        }

        switch command {
        case .escape:
            if !searchQuery.isEmpty { clearSearch() } else { onDismiss() }
        case .moveUp, .moveDown, .pageUp, .pageDown:
            let step = command == .pageUp || command == .pageDown ? 6 : 1
            moveSelection(delta: command == .moveUp || command == .pageUp ? -step : step)
        case .jumpTop, .jumpBottom:
            let atEnd = command == .jumpBottom
            if let id = atEnd ? history.ids.last : history.ids.first {
                history.showBoundaryPage(atEnd: atEnd)
                selectRow(id)
                keyboardScrollTick &+= 1
            }
        case .submitPrimary, .submitAlternate, .submitPlainText:
            if let item = currentActiveItem { submit(command, item: item) }
        case .nextTab, .previousTab:
            cycleFilterTab(delta: command == .nextTab ? 1 : -1)
        case .selectQuickSlot(let slot):
            let index = slot - 1
            guard history.ids.indices.contains(index),
                  let item = displayedItem(id: history.ids[index]) else { return false }
            coordinator.performClipboardReturnAction(item)
        case .togglePin:
            guard let item = currentActiveItem else { return false }
            coordinator.store.enqueueTogglePin(id: item.id)
        case .deleteSelected:
            guard let item = currentActiveItem else { return false }
            deleteItem(item)
        case .undo:
            guard coordinator.canUndoClipboardDeletion else { return false }
            undoDeletion()
        case .openPrimaryLink:
            guard let item = currentActiveItem else { return false }
            return openPrimaryTarget(for: item)
        case .pinToScreen:
            guard let item = currentActiveItem else { return false }
            pinToScreen(item)
        case .toggleQuickLook, .spaceQuickLook:
            guard currentActiveItem != nil else { return false }
            openQuickLook()
        case .toggleShortcutsHelp:
            showShortcuts()
        case .focusSearch:
            panelState.focusSearch(selectAll: true)
        }
        return true
    }

    private func submit(_ command: ClipboardPanelCommand, item: ClipboardItem) {
        if command == .submitPlainText {
            guard item.canSubmitText else { return }
            coordinator.performClipboardPlainTextAction(item)
        } else {
            coordinator.performClipboardReturnAction(item, alternate: command == .submitAlternate)
        }
    }

    private func openQuickLook() {
        guard !hasStaleResults, currentActiveItem != nil else { return }
        panelState.focusList()
        panelState.isShowingShortcutsHelp = false
        panelState.isShowingQuickLook = true
    }

    private func showShortcuts() {
        pendingSubmit = nil
        panelState.focusList()
        panelState.isShowingQuickLook = false
        panelState.isShowingShortcutsHelp = true
    }

    private func selectRow(_ id: UUID) {
        pendingSubmit = nil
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
            selectionToRestore = selectionToRestore ?? item.id
            selectedItemID = history.selection(afterDeleting: item.id, selected: active)
            if let selectedItemID { history.reveal(selectedItemID) }
            keyboardScrollTick &+= 1
        }
        clearInlineToast()
        coordinator.deleteClipboardItem(item)
    }

    private func undoDeletion() {
        pendingSubmit = nil
        coordinator.undoLastClipboardDeletion()
    }

    private func pinToScreen(_ item: ClipboardItem) {
        let presentation = panelState.presentationToken
        coordinator.pinClipboardItem(item) { message in
            guard panelState.isPresented, panelState.presentationToken == presentation else { return }
            showInlineToast(message)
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

    private func openPrimaryTarget(for item: ClipboardItem) -> Bool {
        if item.kind == .link {
            let presentation = panelState.presentationToken
            Task { @MainActor in
                let text = await coordinator.store.loadText(for: item)
                guard panelState.isPresented, panelState.presentationToken == presentation else { return }
                guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let url = ClipboardDetailPane.openableURL(from: raw) else {
                    showInlineToast("无法读取完整链接")
                    return
                }
                NSWorkspace.shared.open(url)
            }
            return true
        }
        let trait = rowCache.traits(for: item).value
        switch trait {
        case .email(let email):
            let addr = email.lowercased().hasPrefix("mailto:") ? email : "mailto:\(email)"
            if let url = URL(string: addr) {
                NSWorkspace.shared.open(url)
                return true
            }
        case .phone(let phone):
            let digits = phone.filter { $0.isNumber || $0 == "+" }
            if let url = URL(string: "tel:\(digits)") {
                NSWorkspace.shared.open(url)
                return true
            }
        case .filePath:
            coordinator.revealClipboardItemInFinder(item)
            return true
        case .color, .code, .plain:
            break
        }
        if item.kind == .image {
            coordinator.revealClipboardItemInFinder(item)
            return true
        }
        return false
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

    private var hasStaleResults: Bool {
        searchFailed || history.query != searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) ||
            history.kind != selectedKind
    }

    private func refreshFilteredItems(resetSelection: Bool, debounce: Bool = false) {
        panelState.cancelSearch()
        searchFailed = false
        if let pending = pendingSubmit,
           pending.query != searchQuery || pending.kind != selectedKind ||
           pending.presentation != panelState.presentationToken || pending.revision != coordinator.store.revision {
            pendingSubmit = nil
        }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let revision = query.isEmpty ? coordinator.store.orderRevision : coordinator.store.revision
        let reset = resetSelection || history.query != query || history.kind != selectedKind
        if history.query == query, history.revision == revision {
            if history.kind != selectedKind || !Calendar.current.isDate(referenceDate, inSameDayAs: history.startOfToday) {
                applyMatches(history.matches, query: query, resetSelection: reset)
            } else if reset {
                history.showBoundaryPage(atEnd: false)
                selectedItemID = history.ids.first
                keyboardScrollTick &+= 1
            }
            completePendingSubmit()
            return
        }
        guard !query.isEmpty else {
            applyMatches(nil, query: query, resetSelection: reset)
            completePendingSubmit()
            return
        }

        let presentation = panelState.presentationToken
        let kind = selectedKind
        let shouldDebounce = debounce && pendingSubmit == nil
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
                completePendingSubmit()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, panelState.isPresented,
                      presentation == panelState.presentationToken,
                      revision == coordinator.store.revision else { return }
                pendingSubmit = nil
                searchFailed = true
            }
        }
    }

    private func completePendingSubmit() {
        guard let pending = pendingSubmit else { return }
        pendingSubmit = nil
        guard panelState.isPresented, !hasStaleResults,
              pending.query == searchQuery, pending.kind == selectedKind,
              pending.revision == coordinator.store.revision,
              pending.presentation == panelState.presentationToken,
              ContinuousClock.now < pending.deadline, let item = currentActiveItem else { return }
        submit(pending.command, item: item)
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
        if index.ids.isEmpty { panelState.isShowingQuickLook = false }
    }

    private func rowModel(
        for item: ClipboardItem,
        section: ClipboardRowSection,
        trait: ClipboardTextTrait
    ) -> ClipboardRowModel {
        let query = history.query
        let slot = history.locations[item.id].flatMap { $0.display < 9 ? $0.display + 1 : nil }
        let relativeTime = Self.formatRelativeTime(
            item.updatedAt,
            relativeTo: referenceDate,
            startOfToday: history.startOfToday,
            startOfYesterday: history.startOfYesterday
        )
        return rowCache.model(
            for: item,
            query: query,
            revision: coordinator.store.revision,
            section: section,
            trait: trait,
            slot: slot,
            relativeTime: relativeTime
        ) {
            let snippet = query.isEmpty ? nil : searchMatchSnippet(for: item, query: query)
            let title = snippet?.text ?? rowDisplayTitle(for: item)
            let subtitle = rowSubtitle(for: item, relativeTime: relativeTime)
            let appMatches = ClipboardSearchHighlighter.matchRanges(of: query, in: item.sourceAppName ?? "")
            let needsMatch = !query.isEmpty && snippet == nil && appMatches.isEmpty &&
                (item.isTextContentTruncated || item.isOCRTextTruncated)
            return ClipboardRowModel(
                id: item.id,
                section: section,
                kind: item.kind,
                title: title,
                titleMatchRanges: snippet?.matchRanges ?? [],
                subtitle: subtitle,
                subtitleMatchRanges: appMatches,
                lookup: needsMatch ? .init(id: item.id, query: query, revision: coordinator.store.revision) : nil,
                hasOCRText: item.hasOCRText,
                hasQRCodes: item.hasQRCodes,
                imageFileName: item.imageFileName,
                imageURL: coordinator.store.imageURL(for: item),
                sourceAppBundleID: item.sourceAppBundleID,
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
        if item.kind == .image, let ocr = item.ocrText, item.hasOCRText {
            let collapsed = ClipboardSearchHighlighter.collapseWhitespace(ocr)
            if !collapsed.isEmpty {
                return String(collapsed.prefix(100))
            }
        }
        if item.kind == .link, let text = item.textContent,
           let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
           let host = url.host {
            let last = url.lastPathComponent
            return last.isEmpty || last == "/" ? host : host + "/" + last
        }
        return item.previewTitle
    }

    private func searchMatchSnippet(for item: ClipboardItem, query: String) -> ClipboardSearchSnippet? {
        if let text = item.textContent,
           let snippet = ClipboardSearchHighlighter.snippet(in: text, query: query, leadingContext: 5) {
            return snippet
        }
        if let ocr = item.ocrText,
           let snippet = ClipboardSearchHighlighter.snippet(in: ocr, query: query, leadingContext: 5) {
            return snippet
        }
        for code in item.detectedQRCodes {
            if let snippet = ClipboardSearchHighlighter.snippet(in: code, query: query, leadingContext: 5) {
                return snippet
            }
        }
        return nil
    }

    private func rowSubtitle(for item: ClipboardItem, relativeTime: String) -> String {
        var parts: [String] = []
        if let app = item.sourceAppName, !app.isEmpty {
            parts.append(app)
        }
        parts.append(relativeTime)
        return parts.joined(separator: " · ")
    }

    private func makeAccessibilitySummary(
        item: ClipboardItem,
        title: String,
        relativeTime: String
    ) -> String {
        var parts: [String] = [item.kind.displayName]
        if let app = item.sourceAppName, !app.isEmpty {
            parts.append("来自 \(app)")
        }
        parts.append(relativeTime)
        if item.isPinned {
            parts.append("已置顶")
        }
        parts.append(title)
        return parts.joined(separator: "，")
    }

    private static let shortTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    private static func formatRelativeTime(_ date: Date, relativeTo now: Date) -> String {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-86_400)
        return formatRelativeTime(
            date,
            relativeTo: now,
            startOfToday: startOfToday,
            startOfYesterday: startOfYesterday
        )
    }

    private static func formatRelativeTime(
        _ date: Date,
        relativeTo now: Date,
        startOfToday: Date,
        startOfYesterday: Date
    ) -> String {
        let delta = max(0, now.timeIntervalSince(date))
        if delta < 60 {
            return "刚刚"
        }
        if delta < 3600 {
            return "\(Int(delta / 60)) 分钟前"
        }
        if date >= startOfToday {
            return shortTimeFormatter.string(from: date)
        }
        if date >= startOfYesterday {
            return "昨天 \(shortTimeFormatter.string(from: date))"
        }
        return shortDateFormatter.string(from: date)
    }
}

/// Keep row work inside the child body. SwiftUI can inspect the IDs of all lazy-stack
/// children without computing titles, text traits or highlighted snippets for them.
private struct ClipboardLazyRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}
