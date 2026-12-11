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

    @State private var searchQuery = ""
    @State private var selectedKind: ClipboardContentKind? = nil
    @State private var selectedItemID: UUID?
    @State private var rowModels: [ClipboardRowModel] = []
    @State private var groupedSections: [ClipboardSectionGroup] = []
    @State private var itemLookup: [UUID: ClipboardItem] = [:]
    @State private var traitLookup: [UUID: ClipboardTextTrait] = [:]
    @State private var itemIndexLookup: [UUID: Int] = [:]
    @State private var totalMatchCount: Int = 0
    @State private var kindCounts: [ClipboardContentKind: Int] = [:]
    @State private var unpinnedItemCount: Int = 0
    @State private var keyboardScrollTick: Int = 0
    @State private var referenceDate = Date()
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var pathVerificationTask: Task<Void, Never>?
    @State private var staticTraitCache: [UUID: ClipboardTextTrait] = [:]
    @State private var verifiedFilePathCache: [String: Bool] = [:]
    @State private var inlineToastMessage: String?
    @State private var inlineToastTask: Task<Void, Never>?
    @State private var dismissedDeletionToken: Int = -1
    @FocusState private var isSearchFocused: Bool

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
            .onChange(of: panelState.presentationToken) { _, _ in
                guard panelState.isPresented else { return }
                referenceDate = Date()
                panelState.onKeyCommand = { command in
                    handleKeyCommand(command)
                }
                refreshFilteredItems(resetSelection: false)
                isSearchFocused = true
            }
        }
    }

    @ViewBuilder
    private func activePanelBody(theme: ClipboardGlassTheme) -> some View {
        let activeItem = selectedItemID.flatMap { itemLookup[$0] } ?? rowModels.first.flatMap { itemLookup[$0.id] }
        let activeID = activeItem?.id
        let activeTrait = activeID.flatMap { traitLookup[$0] } ?? .plain
        let shape = RoundedRectangle(cornerRadius: Self.panelCornerRadius, style: .continuous)

        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topHeaderArea(theme: theme)
                hairlineHorizontal(theme: theme)
                contentSplit(activeItem: activeItem, activeID: activeID, activeTrait: activeTrait, theme: theme)
                hairlineHorizontal(theme: theme)
                footerBar(theme: theme)
            }

            if let banner = activeBannerState {
                ClipboardInlineBanner(
                    message: banner.message,
                    systemImage: banner.systemImage,
                    undoTitle: banner.isUndoable ? "撤销" : nil,
                    theme: theme,
                    onUndo: banner.isUndoable ? {
                        coordinator.undoLastClipboardDeletion()
                        showInlineToast("已恢复删除的记录")
                    } : nil,
                    onDismiss: {
                        if banner.isUndoable {
                            dismissedDeletionToken = coordinator.clipboardDeletionToken
                        } else {
                            clearInlineToast()
                        }
                    }
                )
                .padding(.bottom, 44)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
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
                    returnAction: coordinator.settings.clipboardReturnAction,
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
        .onAppear {
            guard panelState.isPresented else { return }
            referenceDate = Date()
            panelState.onKeyCommand = { command in
                handleKeyCommand(command)
            }
            refreshFilteredItems(resetSelection: rowModels.isEmpty)
            isSearchFocused = true
        }
        .onChange(of: searchQuery) { _, newValue in
            guard panelState.isPresented else { return }
            scheduleSearchRefresh(query: newValue)
        }
        .onChange(of: selectedKind) { _, _ in
            guard panelState.isPresented else { return }
            refreshFilteredItems(resetSelection: true)
        }
        .onChange(of: coordinator.store.revision) { _, _ in
            guard panelState.isPresented else { return }
            referenceDate = Date()
            refreshFilteredItems(resetSelection: false)
        }
        .onChange(of: coordinator.clipboardDeletionToken) { _, _ in
            if coordinator.pendingDeletion == nil {
                dismissedDeletionToken = -1
            }
        }
    }

    private struct BannerDisplayState {
        let message: String
        let systemImage: String
        let isUndoable: Bool
    }

    private var activeBannerState: BannerDisplayState? {
        if let pending = coordinator.pendingDeletion,
           dismissedDeletionToken != coordinator.clipboardDeletionToken {
            return BannerDisplayState(
                message: pending.message,
                systemImage: "trash.fill",
                isUndoable: true
            )
        }
        if let message = inlineToastMessage {
            return BannerDisplayState(
                message: message,
                systemImage: "checkmark.circle.fill",
                isUndoable: false
            )
        }
        return nil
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
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(isSearchFocused ? theme.secondaryText : theme.tertiaryText)
                    .font(.system(size: 15, weight: .regular))
                    .accessibilityHidden(true)

                TextField("搜索剪贴板、链接、来源应用或图片文字…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(ClipboardType.search())
                    .foregroundStyle(.primary)
                    .focused($isSearchFocused)
                    .accessibilityLabel("搜索剪贴板历史")

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(theme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .help("清除搜索 (Esc)")
                    .accessibilityLabel("清除搜索")
                }

                MinimalIconButton(
                    systemImage: "viewfinder",
                    accessibilityTitle: {
                        if let label = coordinator.settings.binding(for: .captureRegion)?.displayLabel {
                            return "局部截屏 (\(label))"
                        }
                        return "局部截屏"
                    }(),
                    theme: theme
                ) {
                    onDismiss()
                    coordinator.startRegionCapture()
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 13)
            .padding(.bottom, 9)

            HStack(spacing: 2) {
                filterTab(title: "全部", count: totalMatchCount, kind: nil, theme: theme)
                ForEach(ClipboardContentKind.allCases, id: \.self) { kind in
                    filterTab(
                        title: kind.displayName,
                        count: kindCounts[kind] ?? 0,
                        kind: kind,
                        theme: theme
                    )
                }

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 9)
        }
        .background(theme.headerWash)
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
                if rowModels.isEmpty {
                    emptyStateView(theme: theme)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(groupedSections) { group in
                                    sectionHeader(title: group.section.title, count: group.rows.count, theme: theme)

                                    ForEach(group.rows) { row in
                                        ClipboardRowView(
                                            row: row,
                                            isSelected: row.id == activeID,
                                            theme: theme,
                                            onTogglePin: {
                                                coordinator.store.togglePin(id: row.id)
                                            },
                                            onDelete: {
                                                if let item = itemLookup[row.id] {
                                                    coordinator.deleteClipboardItem(item)
                                                }
                                            }
                                        )
                                        .equatable()
                                        .id(row.id)
                                        .contentShape(Rectangle())
                                        .simultaneousGesture(
                                            TapGesture(count: 2).onEnded {
                                                if let item = itemLookup[row.id] {
                                                    coordinator.performClipboardReturnAction(item)
                                                }
                                            }
                                        )
                                        .simultaneousGesture(
                                            TapGesture(count: 1).onEnded {
                                                if selectedItemID != row.id {
                                                    selectedItemID = row.id
                                                }
                                            }
                                        )
                                        .contextMenu {
                                            if let item = itemLookup[row.id] {
                                                rowContextMenu(
                                                    for: item,
                                                    trait: traitLookup[row.id] ?? .plain
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.top, 6)
                            .padding(.bottom, 12)
                        }
                        .frame(width: listWidth)
                        .onChange(of: keyboardScrollTick) { _, _ in
                            if let targetID = selectedItemID {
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
                            relativeTime: Self.formatRelativeTime(item.updatedAt, relativeTo: referenceDate),
                            coordinator: coordinator,
                            theme: theme,
                            onOpenQuickLook: {
                                panelState.isShowingShortcutsHelp = false
                                panelState.isShowingQuickLook = true
                            },
                            onShowToast: { message in
                                showInlineToast(message)
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.detailSurface)
                    }
                }
            }
        }
    }

    private func sectionHeader(title: String, count: Int, theme: ClipboardGlassTheme) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(ClipboardType.caption(.semibold))
                .foregroundStyle(theme.tertiaryText)
            Text("\(count)")
                .font(ClipboardType.micro(.regular))
                .monospacedDigit()
                .foregroundStyle(theme.tertiaryText.opacity(0.8))
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 3)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func rowContextMenu(for item: ClipboardItem, trait: ClipboardTextTrait) -> some View {
        let returnAction = coordinator.settings.clipboardReturnAction

        Button {
            coordinator.performClipboardReturnAction(item, alternate: false)
        } label: {
            Label(returnAction.title, systemImage: returnAction == .paste ? "arrow.turn.down.left" : "doc.on.doc")
        }

        Button {
            coordinator.performClipboardReturnAction(item, alternate: true)
        } label: {
            Label(returnAction.alternate.title, systemImage: returnAction.alternate == .paste ? "arrow.turn.down.left" : "doc.on.doc")
        }

        if item.kind != .image || item.hasOCRText {
            Button {
                coordinator.performClipboardPlainTextAction(item)
            } label: {
                Label("以纯文本\(returnAction.shortLabel)", systemImage: "doc.plaintext")
            }
        }

        Divider()

        Button {
            selectedItemID = item.id
            panelState.isShowingQuickLook = true
        } label: {
            Label("快速预览", systemImage: "eye")
        }

        Button {
            coordinator.pinClipboardItem(item)
            showInlineToast("已贴到屏幕")
        } label: {
            Label("贴到屏幕", systemImage: ClipboardGlyph.pinToScreen)
        }

        Button {
            coordinator.store.togglePin(id: item.id)
        } label: {
            Label(item.isPinned ? "取消置顶" : "置顶", systemImage: item.isPinned ? "pin.slash" : ClipboardGlyph.pinToTop)
        }

        if item.kind == .link,
           let raw = item.textContent?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = ClipboardDetailPane.openableURL(from: raw) {
            Divider()
            Button {
                NSWorkspace.shared.open(url)
            } label: {
                Label("在浏览器中打开", systemImage: "arrow.up.right")
            }
        } else if item.kind == .image {
            Divider()
            Button {
                coordinator.revealClipboardItemInFinder(item)
            } label: {
                Label("在 Finder 中显示原图", systemImage: "folder")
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
                    Label("在 Finder 中显示", systemImage: "folder")
                }
            case .color, .code, .plain:
                EmptyView()
            }
        }

        Divider()

        Button(role: .destructive) {
            coordinator.deleteClipboardItem(item)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    // MARK: - Empty States

    @ViewBuilder
    private func emptyStateView(theme: ClipboardGlassTheme) -> some View {
        let hasQuery = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasAnyHistory = !coordinator.store.items.isEmpty

        let iconName: String = {
            if hasQuery { return "magnifyingglass" }
            if let kind = selectedKind { return kind.systemImage }
            return "clipboard"
        }()

        let titleText: String = {
            if hasQuery { return "未找到匹配条目" }
            if let kind = selectedKind, hasAnyHistory { return "暂无\(kind.displayName)记录" }
            return "暂无剪贴板记录"
        }()

        let subtitleText: String = {
            if hasQuery {
                return selectedKind != nil ? "当前分类下没有结果，可以切换回全部分类或更换关键词" : "尝试更换关键词，支持搜索正文、链接、应用名与图片 OCR 文字"
            }
            if let kind = selectedKind, hasAnyHistory {
                return "复制\(kind.displayName)后会出现在这里，其他分类中共有 \(coordinator.store.items.count) 条记录"
            }
            return "复制文本、链接或图片后将自动出现在这里"
        }()

        VStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(theme.tertiaryText)
                .frame(width: 48, height: 48)
                .background(theme.subtleSurface, in: Circle())
                .overlay(Circle().strokeBorder(theme.hairline, lineWidth: 0.5))

            VStack(spacing: 5) {
                Text(titleText)
                    .font(ClipboardType.body(.medium))
                    .foregroundStyle(theme.secondaryText)

                Text(subtitleText)
                    .font(ClipboardType.caption())
                    .foregroundStyle(theme.tertiaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            HStack(spacing: 8) {
                if hasQuery && selectedKind != nil {
                    MinimalButton(title: "在全部分类中搜索", style: .primary, compact: true, theme: theme) {
                        setSelectedKind(nil)
                    }
                } else if !hasQuery && selectedKind != nil && hasAnyHistory {
                    MinimalButton(title: "查看全部", style: .primary, compact: true, theme: theme) {
                        setSelectedKind(nil)
                    }
                }

                if hasQuery {
                    MinimalButton(title: "清除搜索", style: .secondary, compact: true, theme: theme) {
                        searchQuery = ""
                    }
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Footer

    private func footerBar(theme: ClipboardGlassTheme) -> some View {
        let returnLabel = coordinator.settings.clipboardReturnAction.shortLabel

        return HStack(spacing: 12) {
            keyHint("↑↓", label: "选择", theme: theme)
            keyHint("↵", label: returnLabel, theme: theme)
            keyHint("Space", label: "预览", theme: theme)
            keyHint("Esc", label: searchQuery.isEmpty ? "关闭" : "清搜索", theme: theme)

            MinimalIconButton(
                systemImage: "questionmark.circle",
                accessibilityTitle: "查看全部快捷键 (⌘/)",
                size: 22,
                iconSize: 11.5,
                theme: theme
            ) {
                panelState.isShowingQuickLook = false
                panelState.isShowingShortcutsHelp.toggle()
            }

            Spacer()

            Text("\(rowModels.count) 项")
                .font(ClipboardType.caption())
                .monospacedDigit()
                .foregroundStyle(theme.tertiaryText)

            MinimalMenuButton(
                systemImage: "ellipsis.circle",
                accessibilityTitle: "更多选项",
                size: 24,
                iconSize: 12.5,
                theme: theme
            ) {
                Button {
                    onDismiss()
                    coordinator.startRegionCapture()
                } label: {
                    Label("局部截屏", systemImage: "viewfinder")
                }

                Menu {
                    ForEach(ClipboardReturnAction.allCases) { action in
                        Button {
                            coordinator.settings.clipboardReturnAction = action
                        } label: {
                            if coordinator.settings.clipboardReturnAction == action {
                                Label(action.title, systemImage: "checkmark")
                            } else {
                                Text(action.title)
                            }
                        }
                    }
                } label: {
                    Label("回车默认操作", systemImage: "return")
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
                    Label("偏好设置…", systemImage: "gearshape")
                }

                if unpinnedItemCount > 0 {
                    Divider()
                    Button(role: .destructive) {
                        coordinator.clearUnpinnedClipboardItems()
                    } label: {
                        Label("清空未置顶条目 (\(unpinnedItemCount) 项)", systemImage: "trash")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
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
        // Overlay-specific handling first
        if panelState.isShowingShortcutsHelp {
            switch command {
            case .escape, .toggleShortcutsHelp:
                panelState.isShowingShortcutsHelp = false
                return true
            default:
                return true
            }
        }

        if panelState.isShowingQuickLook {
            switch command {
            case .escape, .toggleQuickLook, .spaceQuickLook:
                panelState.isShowingQuickLook = false
                return true
            case .moveUp:
                moveSelection(delta: -1)
                return true
            case .moveDown:
                moveSelection(delta: 1)
                return true
            case .submitPrimary:
                if let item = currentActiveItem {
                    coordinator.performClipboardReturnAction(item, alternate: false)
                    return true
                }
                return false
            case .submitAlternate:
                if let item = currentActiveItem {
                    coordinator.performClipboardReturnAction(item, alternate: true)
                    return true
                }
                return false
            default:
                return true
            }
        }

        switch command {
        case .escape:
            if !searchQuery.isEmpty {
                searchQuery = ""
                return true
            }
            onDismiss()
            return true

        case .moveUp:
            moveSelection(delta: -1)
            return true

        case .moveDown:
            moveSelection(delta: 1)
            return true

        case .pageUp:
            moveSelection(delta: -6)
            return true

        case .pageDown:
            moveSelection(delta: 6)
            return true

        case .jumpTop:
            if let first = rowModels.first {
                selectedItemID = first.id
                keyboardScrollTick &+= 1
                return true
            }
            return false

        case .jumpBottom:
            if let last = rowModels.last {
                selectedItemID = last.id
                keyboardScrollTick &+= 1
                return true
            }
            return false

        case .submitPrimary:
            if let item = currentActiveItem {
                coordinator.performClipboardReturnAction(item, alternate: false)
                return true
            }
            return false

        case .submitAlternate:
            if let item = currentActiveItem {
                coordinator.performClipboardReturnAction(item, alternate: true)
                return true
            }
            return false

        case .submitPlainText:
            if let item = currentActiveItem {
                coordinator.performClipboardPlainTextAction(item)
                return true
            }
            return false

        case .nextTab:
            cycleFilterTab(delta: 1)
            return true

        case .previousTab:
            cycleFilterTab(delta: -1)
            return true

        case .selectQuickSlot(let slot):
            let index = slot - 1
            guard rowModels.indices.contains(index),
                  let item = itemLookup[rowModels[index].id] else {
                return false
            }
            coordinator.performClipboardReturnAction(item, alternate: false)
            return true

        case .togglePin:
            guard let item = currentActiveItem else { return false }
            coordinator.store.togglePin(id: item.id)
            showInlineToast(item.isPinned ? "已取消置顶" : "已置顶")
            return true

        case .deleteSelected:
            guard let item = currentActiveItem else { return false }
            let nextFallbackID = nextSelectionIDAfterDeleting(item.id)
            selectedItemID = nextFallbackID
            coordinator.deleteClipboardItem(item)
            return true

        case .undo:
            guard coordinator.canUndoClipboardDeletion && searchQuery.isEmpty else {
                return false
            }
            coordinator.undoLastClipboardDeletion()
            showInlineToast("已恢复删除的记录")
            return true

        case .openPrimaryLink:
            guard let item = currentActiveItem else { return false }
            return openPrimaryTarget(for: item)

        case .pinToScreen:
            guard let item = currentActiveItem else { return false }
            coordinator.pinClipboardItem(item)
            showInlineToast("已贴到屏幕")
            return true

        case .toggleQuickLook:
            guard currentActiveItem != nil else { return false }
            panelState.isShowingQuickLook = true
            return true

        case .spaceQuickLook:
            guard searchQuery.isEmpty, currentActiveItem != nil else { return false }
            panelState.isShowingQuickLook = true
            return true

        case .toggleShortcutsHelp:
            panelState.isShowingShortcutsHelp.toggle()
            return true

        case .focusSearch:
            isSearchFocused = true
            return true
        }
    }

    private var currentActiveItem: ClipboardItem? {
        selectedItemID.flatMap { itemLookup[$0] } ?? rowModels.first.flatMap { itemLookup[$0.id] }
    }

    private func cycleFilterTab(delta: Int) {
        let tabs: [ClipboardContentKind?] = [nil] + ClipboardContentKind.allCases.map { Optional($0) }
        guard let currentIndex = tabs.firstIndex(of: selectedKind) else { return }
        let nextIndex = (currentIndex + delta + tabs.count) % tabs.count
        setSelectedKind(tabs[nextIndex])
    }

    private func nextSelectionIDAfterDeleting(_ deletingID: UUID) -> UUID? {
        guard let idx = itemIndexLookup[deletingID] else { return nil }
        if idx + 1 < rowModels.count {
            return rowModels[idx + 1].id
        }
        if idx - 1 >= 0 {
            return rowModels[idx - 1].id
        }
        return nil
    }

    private func openPrimaryTarget(for item: ClipboardItem) -> Bool {
        if item.kind == .link,
           let raw = item.textContent?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = ClipboardDetailPane.openableURL(from: raw) {
            NSWorkspace.shared.open(url)
            return true
        }
        let trait = traitLookup[item.id] ?? .plain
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

    private func scheduleSearchRefresh(query: String) {
        searchDebounceTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            refreshFilteredItems(resetSelection: true)
            return
        }
        searchDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(75))
            guard !Task.isCancelled, panelState.isPresented else { return }
            refreshFilteredItems(resetSelection: true)
        }
    }

    private func refreshFilteredItems(resetSelection: Bool) {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let allMatching: [ClipboardItem] = trimmedQuery.isEmpty
            ? coordinator.store.items
            : coordinator.store.search(query: trimmedQuery, kind: nil)

        var counts: [ClipboardContentKind: Int] = [:]
        for item in allMatching {
            counts[item.kind, default: 0] += 1
        }
        totalMatchCount = allMatching.count
        kindCounts = counts

        let results: [ClipboardItem]
        if let selectedKind {
            results = allMatching.filter { $0.kind == selectedKind }
        } else {
            results = allMatching
        }

        var models: [ClipboardRowModel] = []
        var lookup: [UUID: ClipboardItem] = [:]
        var traits: [UUID: ClipboardTextTrait] = [:]
        var indexLookup: [UUID: Int] = [:]
        var sectionBuckets: [ClipboardRowSection: [ClipboardRowModel]] = [:]
        var unverifiedPaths = Set<String>()

        models.reserveCapacity(results.count)
        lookup.reserveCapacity(results.count)
        traits.reserveCapacity(results.count)
        indexLookup.reserveCapacity(results.count)

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-86_400)

        for (idx, item) in results.enumerated() {
            let section = ClipboardRowSection.classify(
                item: item,
                startOfToday: startOfToday,
                startOfYesterday: startOfYesterday
            )

            let trait: ClipboardTextTrait
            if item.kind == .text, let text = item.textContent {
                let baseTrait: ClipboardTextTrait
                if let cached = staticTraitCache[item.id] {
                    baseTrait = cached
                } else {
                    baseTrait = ClipboardTextInspector.fastTrait(for: text)
                    staticTraitCache[item.id] = baseTrait
                }
                if baseTrait == .plain, let candidatePath = ClipboardTextInspector.candidateFilePath(for: text) {
                    if let exists = verifiedFilePathCache[candidatePath] {
                        trait = exists ? .filePath(candidatePath) : .plain
                    } else {
                        unverifiedPaths.insert(candidatePath)
                        trait = .plain
                    }
                } else {
                    trait = baseTrait
                }
            } else {
                trait = .plain
            }

            let title = rowDisplayTitle(for: item)
            let titleMatches = trimmedQuery.isEmpty
                ? []
                : ClipboardSearchHighlighter.matchRanges(of: trimmedQuery, in: title)
            let snippet = (trimmedQuery.isEmpty || !titleMatches.isEmpty)
                ? nil
                : searchMatchSnippet(for: item, query: trimmedQuery)
            let relativeTime = Self.formatRelativeTime(
                item.updatedAt,
                relativeTo: referenceDate,
                startOfToday: startOfToday,
                startOfYesterday: startOfYesterday
            )
            let subtitle = rowSubtitle(for: item, relativeTime: relativeTime)

            let model = ClipboardRowModel(
                id: item.id,
                section: section,
                kind: item.kind,
                title: title,
                titleMatchRanges: titleMatches,
                subtitle: subtitle,
                searchMatchSnippet: snippet,
                isPinned: item.isPinned,
                hasOCRText: item.hasOCRText,
                hasQRCodes: item.hasQRCodes,
                imageFileName: item.imageFileName,
                imageURL: coordinator.store.imageURL(for: item),
                sourceAppName: item.sourceAppName,
                sourceAppBundleID: item.sourceAppBundleID,
                trait: trait,
                quickSlotIndex: idx < 9 ? idx + 1 : nil,
                accessibilitySummary: makeAccessibilitySummary(
                    item: item,
                    title: title,
                    relativeTime: relativeTime
                )
            )
            models.append(model)
            lookup[item.id] = item
            traits[item.id] = trait
            indexLookup[item.id] = idx
            sectionBuckets[section, default: []].append(model)
        }

        if staticTraitCache.count > coordinator.store.items.count + 64 {
            let liveIDs = Set(coordinator.store.items.map(\.id))
            staticTraitCache = staticTraitCache.filter { liveIDs.contains($0.key) }
        }

        rowModels = models
        groupedSections = ClipboardRowSection.allCases.compactMap { section in
            guard let rows = sectionBuckets[section], !rows.isEmpty else { return nil }
            return ClipboardSectionGroup(section: section, rows: rows)
        }
        itemLookup = lookup
        traitLookup = traits
        itemIndexLookup = indexLookup
        unpinnedItemCount = coordinator.store.items.reduce(0) { $0 + ($1.isPinned ? 0 : 1) }

        if resetSelection {
            selectedItemID = results.first?.id
        } else if let currentID = selectedItemID, lookup[currentID] != nil {
            // Keep existing selection.
        } else {
            selectedItemID = results.first?.id
        }

        scheduleFilePathVerificationIfNeeded(unverifiedPaths)
    }

    private func scheduleFilePathVerificationIfNeeded(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }
        pathVerificationTask?.cancel()
        let pathsToCheck = Array(paths)
        pathVerificationTask = Task { @MainActor in
            let results = await Task.detached(priority: .utility) {
                var checked: [String: Bool] = [:]
                checked.reserveCapacity(pathsToCheck.count)
                let fm = FileManager.default
                for path in pathsToCheck {
                    if Task.isCancelled { break }
                    checked[path] = fm.fileExists(atPath: path)
                }
                return checked
            }.value

            guard !Task.isCancelled, panelState.isPresented else { return }
            var foundAnyExistingPath = false
            for (path, exists) in results {
                verifiedFilePathCache[path] = exists
                if exists {
                    foundAnyExistingPath = true
                }
            }
            if foundAnyExistingPath {
                refreshFilteredItems(resetSelection: false)
            }
        }
    }

    private func releaseTransientViewState() {
        searchDebounceTask?.cancel()
        searchDebounceTask = nil
        pathVerificationTask?.cancel()
        pathVerificationTask = nil
        clearInlineToast()
        panelState.onKeyCommand = nil
        rowModels.removeAll(keepingCapacity: false)
        groupedSections.removeAll(keepingCapacity: false)
        itemLookup.removeAll(keepingCapacity: false)
        traitLookup.removeAll(keepingCapacity: false)
        itemIndexLookup.removeAll(keepingCapacity: false)
        staticTraitCache.removeAll(keepingCapacity: false)
        verifiedFilePathCache.removeAll(keepingCapacity: false)
        totalMatchCount = 0
        kindCounts.removeAll(keepingCapacity: false)
        unpinnedItemCount = 0
    }

    private func moveSelection(delta: Int) {
        guard !rowModels.isEmpty else { return }
        guard let currentID = selectedItemID ?? rowModels.first?.id,
              let idx = itemIndexLookup[currentID] else {
            selectedItemID = rowModels.first?.id
            keyboardScrollTick &+= 1
            return
        }
        let nextIdx = max(0, min(rowModels.count - 1, idx + delta))
        let nextID = rowModels[nextIdx].id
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
        return item.previewTitle
    }

    private func searchMatchSnippet(for item: ClipboardItem, query: String) -> ClipboardSearchSnippet? {
        if let text = item.textContent,
           let snippet = ClipboardSearchHighlighter.snippet(in: text, query: query) {
            return snippet
        }
        if let ocr = item.ocrText,
           let snippet = ClipboardSearchHighlighter.snippet(in: ocr, query: query) {
            return snippet
        }
        for code in item.detectedQRCodes {
            if let snippet = ClipboardSearchHighlighter.snippet(in: code, query: query) {
                return snippet
            }
        }
        return nil
    }

    private func rowSubtitle(for item: ClipboardItem, relativeTime: String) -> String {
        var parts: [String] = []
        if item.kind == .image && item.hasOCRText, let w = item.imageWidth, let h = item.imageHeight {
            parts.append("\(w) × \(h)")
        }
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

private struct ClipboardSectionGroup: Identifiable, Equatable {
    let section: ClipboardRowSection
    let rows: [ClipboardRowModel]

    var id: ClipboardRowSection { section }
}
