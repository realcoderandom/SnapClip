import AppKit
import Foundation
import Observation
import SnapClipCore
import SwiftUI

public enum ClipboardInlineOCRState: Equatable, Sendable {
    case idle
    case recognizing
    case empty
    case failed(String)
}

public struct PendingClipboardDeletion {
    let batch: ClipboardDeletionBatch
    var isClear: Bool { batch.isClear }
    public var message: String {
        isClear ? "已清空 \(batch.count) 条未置顶记录" : "已删除 \(batch.count) 条"
    }
}

@MainActor
@Observable
public final class AppCoordinator {
    public let settings: AppSettings
    public let store: ClipboardStore
    public let monitor: ClipboardMonitor
    public let captureService: ScreenCaptureService
    public let visionService: VisionRecognitionService
    public let hotKeyManager: HotKeyManager
    public let pinManager: PinWindowManager

    public private(set) var lastStatusMessage: String?
    public private(set) var inlineOCRStates: [UUID: ClipboardInlineOCRState] = [:]
    /// Bumped whenever a deletion is registered, undone or finalised.
    public var clipboardDeletionToken: Int { deletions.revision }
    public var clipboardUndoToken: Int { deletions.undoToken }
    public var isUndoingDeletion: Bool { deletions.isUndoing }
    public var canUndoClipboardDeletion: Bool { deletions.canUndo }
    public var pendingDeletion: PendingClipboardDeletion? {
        deletions.pending.map { PendingClipboardDeletion(batch: $0) }
    }
    var pendingRemovalCount: Int { deletions.pendingRemovalCount }
    /// Bumped when text is copied without closing the panel (e.g. OCR text, QR payload).
    public private(set) var clipboardFeedbackToken: Int = 0
    let screenAccess = ScreenRecordingAccess()
    private(set) var screenSettingsUnavailable = false
    private var accessibilityGranted = false
    var permissions: PermissionStatus {
        PermissionStatus(screenRecording: screenAccess.isGranted, accessibility: accessibilityGranted)
    }
    private let deletions: ClipboardDeletionSession

    @ObservationIgnored private var clipboardTransfer: Task<Void, Never>?
    private var clipboardPanelController: ClipboardPanelController?
    private var captureOverlayController: CaptureOverlayController?
    @ObservationIgnored private var captureSession: CaptureDisplaySession?
    @ObservationIgnored private var screenAccessTask: Task<Void, Never>?
    @ObservationIgnored var dismissStatusMenuForCapture: (@MainActor () -> Void)?
    @ObservationIgnored private var isStopping = false
    var isCapturing: Bool { captureSession != nil }
    private var visionPanelController: VisionResultPanelController?
    private var settingsWindowController: SettingsWindowController?
    private var backgroundVisionIndexer: ClipboardVisionIndexer?
    private var activeInlineOCRTasks: [UUID: Task<Void, Never>] = [:]

    public init() {
        let settings = AppSettings()
        let store = ClipboardStore(maxItems: settings.maxHistoryCount, loadInBackground: true, usePagedSummaries: true)
        let monitor = ClipboardMonitor(store: store, settings: settings)
        let captureService = ScreenCaptureService()
        let visionService = VisionRecognitionService()
        let hotKeyManager = HotKeyManager()
        let pinManager = PinWindowManager()

        self.settings = settings
        self.store = store
        self.deletions = ClipboardDeletionSession(store: store)
        self.monitor = monitor
        self.captureService = captureService
        self.visionService = visionService
        self.hotKeyManager = hotKeyManager
        self.pinManager = pinManager

        self.backgroundVisionIndexer = ClipboardVisionIndexer(
            visionService: visionService,
            onComplete: { [weak self] itemID, result in
                guard let self else { return }
                let trimmedText = result.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
                self.store.enqueueVisionMetadata(
                    id: itemID,
                    ocrText: trimmedText.isEmpty ? nil : result.fullText,
                    qrCodes: result.barcodes.map(\.payload)
                )
            }
        )

        wireCallbacks()
    }

    public func start() {
        monitor.start()
        hotKeyManager.registerDefaults(from: settings)
    }

    public func stop() async {
        isStopping = true
        finishCaptureOverlay()
        visionPanelController?.hide()
        StatusHUDController.shared.hide()
        clipboardPanelController?.hide()
        clipboardPanelController?.releaseCachedResourcesImmediately()
        settingsWindowController?.close()
        settingsWindowController = nil
        monitor.stop()
        hotKeyManager.unregisterAll()
        backgroundVisionIndexer?.cancelAll()
        for task in activeInlineOCRTasks.values {
            task.cancel()
        }
        activeInlineOCRTasks.removeAll()
        await deletions.finish()
    }

    public func setClipboardImageOCRMode(_ mode: ClipboardImageOCRMode) {
        settings.clipboardImageOCRMode = mode
        if mode == .manual {
            backgroundVisionIndexer?.cancelAll()
        }
    }

    func refreshPermissions() {
        let latest = PermissionsManager.currentStatus()
        screenAccess.refresh(granted: latest.screenRecording)
        if latest.accessibility != accessibilityGranted { accessibilityGranted = latest.accessibility }
    }

    func refreshPastePermission() {
        let canPaste = PasteService.shared.canSynthesizePaste
        if canPaste != accessibilityGranted { accessibilityGranted = canPaste }
    }

    private var hasPasteTarget: Bool {
        clipboardPanelController?.previousFrontmostApp?.isTerminated == false
    }

    var canPasteClipboard: Bool {
        permissions.clipboardAction(.paste, hasTarget: hasPasteTarget) == .paste
    }

    var effectiveClipboardReturnAction: ClipboardReturnAction {
        permissions.clipboardAction(settings.clipboardReturnAction, hasTarget: hasPasteTarget)
    }

    @discardableResult
    public func updateHotKey(_ binding: HotKeyBinding?, for action: HotKeyAction) -> HotKeyChangeFailure? {
        hotKeyManager.update(binding, for: action, in: settings)
    }

    @discardableResult
    public func resetHotKey(for action: HotKeyAction) -> HotKeyChangeFailure? {
        updateHotKey(action.defaultBinding, for: action)
    }

    @discardableResult
    public func resetAllHotKeys() -> HotKeyChangeFailure? {
        hotKeyManager.resetAll(in: settings)
    }

    // MARK: - Actions

    public func toggleClipboardHistory() {
        if clipboardPanelController == nil {
            clipboardPanelController = ClipboardPanelController(coordinator: self)
        }
        clipboardPanelController?.toggle()
    }

    public func startRegionCapture(afterMenuDismissal: Bool = false) {
        resolveScreenAccess(.capture, afterMenuDismissal: afterMenuDismissal)
    }

    func resolveScreenAccess(_ intent: ScreenRecordingAccess.Intent, afterMenuDismissal: Bool = false) {
        guard !isCapturing, screenAccessTask == nil, !isStopping, NSApp.modalWindow == nil else { return }
        let tracking = dismissStatusMenuForCapture != nil
        let menuWindows = tracking ? NSApp.windows.filter(\.isVisible).map { ($0, $0.windowNumber) } : []
        dismissStatusMenuForCapture?()
        screenAccessTask = Task { @MainActor [weak self, screenAccess] in
            let action = await screenAccess.resolve(intent)
            guard let self, !Task.isCancelled else { return }
            self.screenAccessTask = nil
            guard !self.isStopping, !self.isCapturing, NSApp.modalWindow == nil else { return }
            switch action {
            case .none: return
            case .showHint:
                self.showHUD("请从 SnapClip 菜单打开录屏权限设置", systemImage: "lock", duration: .seconds(2))
            case .openSettings:
                self.screenSettingsUnavailable = !PermissionsManager.openScreenRecordingSettings()
                if self.screenSettingsUnavailable { self.openSettings(tab: .permissions) }
            case .capture:
                self.beginRegionCapture(afterMenuDismissal: afterMenuDismissal || tracking, menuWindows: menuWindows)
            }
        }
    }

    private func beginRegionCapture(afterMenuDismissal: Bool, menuWindows: [(NSWindow, Int)]) {
        guard let screen = Self.screenContainingMouse() ?? NSScreen.main ?? NSScreen.screens.first,
              let displayID = screen.displayID else {
            handleCaptureFailure(.displayNotFound)
            return
        }
        let session = CaptureDisplaySession(
            screen: screen, displayID: displayID,
            onCancel: { [weak self] in self?.finishCaptureOverlay() },
            onDisplayChange: { [weak self] in
                self?.finishCaptureOverlay()
                self?.showHUD("显示器已变化，请重新截屏", systemImage: "display")
            }
        )
        captureSession = session

        // Exclude only windows dismissed for this request. Intentional desktop
        // content such as pinned screenshots must remain in the captured image.
        let clipboardVisible = clipboardPanelController?.isVisible == true
        let needsRefresh = afterMenuDismissal || dismissStatusMenuForCapture != nil || clipboardVisible
            || visionPanelController?.isVisible == true || StatusHUDController.shared.isVisible
        let visible = menuWindows + (needsRefresh ? NSApp.windows.filter(\.isVisible).map { ($0, $0.windowNumber) } : [])
        dismissStatusMenuForCapture?()
        if clipboardVisible {
            clipboardPanelController?.hide(restoreFocus: false)
        } else {
            cancelClipboardTransfer()
        }
        visionPanelController?.hide()
        StatusHUDController.shared.hide()
        let excluded = Set(visible.compactMap { window, number -> CGWindowID? in
            guard !window.isVisible, number > 0 else { return nil }
            return CGWindowID(exactly: number)
        })
        session.task = Task { @MainActor [weak self, weak session] in
            guard let self, let session, self.captureSession === session else { return }
            do {
                if needsRefresh {
                    await session.waitForRefresh(on: screen)
                }
                try Task.checkCancellation()
                let snapshot = try await session.measureSnapshot {
                    try await self.captureService.captureDisplaySnapshot(
                        displayID: displayID,
                        scaleFactor: session.scale,
                        excludingWindowIDs: excluded
                    )
                }
                guard !Task.isCancelled, self.captureSession === session else { return }
                self.screenAccess.recordCapture(granted: true)
                guard let screen = session.currentScreen else { throw ScreenCaptureError.displayNotFound }
                session.releaseStartupEscape()
                let overlay = CaptureOverlayController(
                    screen: screen,
                    snapshot: snapshot,
                    coordinator: self
                )
                self.captureOverlayController = overlay
                overlay.show()
                session.finishStartup(overlayReady: true)
            } catch {
                guard !Task.isCancelled, self.captureSession === session else { return }
                self.finishCaptureOverlay()
                if !(error is CancellationError) {
                    self.handleCaptureFailure(ScreenCaptureError.classify(error))
                }
            }
        }
    }

    public func finishCaptureOverlay() {
        screenAccessTask?.cancel()
        screenAccessTask = nil
        captureSession?.invalidate()
        captureSession = nil
        captureOverlayController?.close()
        captureOverlayController = nil
    }

    func deliverCapture(
        _ output: CaptureExportRequest.Output,
        from overlay: CaptureOverlayController,
        ticket: ClipboardMonitor.CopyTicket?,
        resumeEditing: @escaping @MainActor (String?) -> Void
    ) {
        guard captureOverlayController === overlay else { return }
        switch output {
        case .copy(let pngData, let width, let height):
            guard let ticket else {
                resumeEditing("复制失败，请重试")
                return
            }
            switch publishImagePNG(pngData, width: width, height: height, ticket: ticket) {
            case .written:
                finishCaptureOverlay()
                lastStatusMessage = "截图已复制到剪贴板"
                showHUD("截图已复制到剪贴板", systemImage: "camera.viewfinder", sourceScreen: overlay.screen)
            case .superseded: resumeEditing("剪贴板已更改，未覆盖新内容")
            case .failed: resumeEditing("复制失败，请重试")
            }
        case .pin(let cgImage, let screenRect):
            finishCaptureOverlay()
            let item = PinItem(content: .cgImage(cgImage), title: "截屏贴图", initialScreenRect: screenRect)
            pinManager.pin(item, coordinator: self)
            lastStatusMessage = "已贴图到屏幕"
        case .ocr(let cgImage):
            finishCaptureOverlay()
            analyzeAndPresent(cgImage: cgImage, sourceScreen: overlay.screen)
        case .save(let cgImage):
            saveCGImage(cgImage) { [weak self, weak overlay] outcome in
                guard let self, let overlay, self.captureOverlayController === overlay else { return }
                switch outcome {
                case .saved:
                    self.finishCaptureOverlay()
                    self.showHUD("截图已保存", sourceScreen: overlay.screen)
                case .cancelled: resumeEditing(nil)
                case .failed(let reason): resumeEditing(reason)
                }
            }
        }
    }

    func publishImagePNG(
        _ data: Data, width: Int, height: Int, ticket: ClipboardMonitor.CopyTicket
    ) -> ClipboardMonitor.ImageWriteResult {
        monitor.enqueueImagePNG(data, width: width, height: height, ticket: ticket) { [weak self] created in
            if let created {
                self?.enqueueBackgroundVisionIfEnabled(for: created)
            } else {
                self?.showHUD("图片未保存到历史记录", systemImage: "exclamationmark.circle")
            }
        }
    }

    public func pinLatestClipboardItem() {
        Task { @MainActor in
            await store.waitForPendingChanges()
            guard let latest = store.items.first else {
                lastStatusMessage = "剪贴板历史为空"
                return
            }
            pinClipboardItem(latest)
        }
    }

    public func pinClipboardItem(
        _ item: ClipboardItem, onResult: (@MainActor (String) -> Void)? = nil
    ) {
        Task { @MainActor in
            let content: PinContent
            switch item.kind {
            case .image:
                guard let data = await store.loadImageData(for: item) else {
                    onResult?("无法读取记录")
                    return
                }
                let size = CGSize(width: item.imageWidth ?? 360, height: item.imageHeight ?? 240)
                content = .image(data: data, pixelSize: size)
            case .text, .link:
                guard let text = await store.loadText(for: item), !text.isEmpty else {
                    onResult?("无法读取记录")
                    return
                }
                content = .text(text)
            }
            pinManager.pin(PinItem(content: content, title: item.previewTitle), coordinator: self)
            lastStatusMessage = "已贴到屏幕"
            onResult?("已贴到屏幕")
        }
    }

    func cancelClipboardTransfer() {
        clipboardTransfer?.cancel()
        clipboardTransfer = nil
    }

    func copyRecognizedText(_ item: ClipboardItem, onResult: @escaping @MainActor (String) -> Void) {
        guard item.kind == .image, item.canSubmitText else { return }
        cancelClipboardTransfer()
        let ticket = monitor.beginCopy()
        clipboardTransfer = Task { @MainActor in
            let written = await monitor.copyItemToPasteboardAsync(item, plainText: true, recordText: true, ticket: ticket)
            guard !Task.isCancelled else { return }
            clipboardTransfer = nil
            if written {
                lastStatusMessage = "文本已复制"
                clipboardFeedbackToken &+= 1
            }
            onResult(written ? "已复制识别文字" : "剪贴板已更改或记录不可用")
        }
    }

    private func transfer(_ item: ClipboardItem, action: ClipboardReturnAction, plainText: Bool = false) {
        cancelClipboardTransfer()
        let target = clipboardPanelController?.previousFrontmostApp
        let ticket = monitor.beginCopy()
        clipboardTransfer = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                // A newer transfer may already own the task slot.
                if !Task.isCancelled { self.clipboardTransfer = nil }
            }
            guard let write = await self.monitor.writeHistoryItem(item, plainText: plainText, ticket: ticket) else {
                guard !Task.isCancelled else { return }
                self.showHUD("剪贴板已更改或记录不可用", systemImage: "exclamationmark.circle")
                return
            }
            guard !Task.isCancelled, write.isCurrent else { return }
            self.clipboardPanelController?.dismissAfterTransfer()
            if action == .paste, await PasteService.shared.paste(write, into: target) {
                self.lastStatusMessage = plainText ? "已粘贴纯文本" : "已粘贴"
            } else {
                guard !Task.isCancelled, write.isCurrent else { return }
                if action == .paste { self.refreshPastePermission() }
                self.lastStatusMessage = plainText ? "已复制纯文本" : "已复制到剪贴板"
                self.showHUD(plainText ? "已复制纯文本" : "已复制", systemImage: "doc.on.doc.fill")
            }
        }
    }

    public func copyClipboardItem(_ item: ClipboardItem) {
        transfer(item, action: .copy)
    }

    public func pasteClipboardItem(_ item: ClipboardItem) {
        transfer(item, action: .paste)
    }

    public func performClipboardReturnAction(_ item: ClipboardItem, alternate: Bool = false) {
        let action = permissions.clipboardAction(
            settings.clipboardReturnAction, alternate: alternate, hasTarget: hasPasteTarget
        )
        transfer(item, action: action)
    }

    public func performClipboardPlainTextAction(_ item: ClipboardItem) {
        guard item.canSubmitText else { return }
        transfer(item, action: effectiveClipboardReturnAction, plainText: true)
    }

    public func showHUD(
        _ message: String, systemImage: String = "checkmark.circle.fill",
        duration: Duration = .milliseconds(1100), sourceScreen: NSScreen? = nil
    ) {
        guard !isStopping, !isCapturing else { return }
        StatusHUDController.shared.show(message, systemImage: systemImage, duration: duration, sourceScreen: sourceScreen)
    }

    public func revealClipboardItemInFinder(_ item: ClipboardItem) {
        if let url = store.imageURL(for: item) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        if let text = item.textContent?.trimmingCharacters(in: .whitespacesAndNewlines),
           let path = ClipboardTextInspector.filePath(from: text) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }

    public func saveClipboardImage(_ item: ClipboardItem) {
        guard item.kind == .image else { return }
        clipboardPanelController?.hide(restoreFocus: false)
        Task { @MainActor in
            guard let data = await store.loadImageData(for: item) else { return }
            savePNGWithPanel(data)
        }
    }

    public func inlineOCRState(for itemID: UUID) -> ClipboardInlineOCRState {
        inlineOCRStates[itemID] ?? .idle
    }

    public func recognizeClipboardItemInline(_ item: ClipboardItem, forceRefresh: Bool = false) {
        guard item.kind == .image else { return }

        if !forceRefresh && item.hasVisionMetadata {
            inlineOCRStates.removeValue(forKey: item.id)
            return
        }

        guard activeInlineOCRTasks[item.id] == nil else { return }

        guard let imageURL = store.imageURL(for: item),
              FileManager.default.fileExists(atPath: imageURL.path) else {
            inlineOCRStates[item.id] = .failed("找不到图片文件，无法识别")
            return
        }

        backgroundVisionIndexer?.cancel(itemID: item.id)
        inlineOCRStates[item.id] = .recognizing

        let itemID = item.id
        let vision = visionService
        activeInlineOCRTasks[itemID] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                // A cancelled request may finish after a new one has taken the same slot.
                if !Task.isCancelled { self.activeInlineOCRTasks.removeValue(forKey: itemID) }
            }

            do {
                let result = try await vision.analyze(imageURL: imageURL, priority: .userInitiated)
                guard !Task.isCancelled else { return }

                let trimmedText = result.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalizedText = trimmedText.isEmpty ? nil : result.fullText
                let qrCodes = result.barcodes.map(\.payload)

                self.store.enqueueVisionMetadata(
                    id: itemID,
                    ocrText: normalizedText,
                    qrCodes: qrCodes
                )

                if normalizedText == nil && qrCodes.isEmpty {
                    self.inlineOCRStates[itemID] = .empty
                } else {
                    self.inlineOCRStates.removeValue(forKey: itemID)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.inlineOCRStates[itemID] = .failed(error.localizedDescription)
            }
        }
    }

    public func presentCachedVisionResult(for item: ClipboardItem) {
        guard item.kind == .image, item.hasVisionMetadata else {
            analyzeClipboardItem(item)
            return
        }

        presentVisionPanel { [store] in
            let text = await store.loadOCRText(for: item)
            if item.isOCRTextTruncated && text == nil { throw CocoaError(.fileReadNoSuchFile) }
            let barcodes = item.detectedQRCodes.map { payload in
                DetectedBarcode(payload: payload, symbology: "QR", boundingBox: .zero)
            }
            return VisionAnalysisResult(fullText: text ?? "", textBlocks: [], barcodes: barcodes, processingTimeMs: 0)
        }
    }

    public func clearVisionMetadata(for item: ClipboardItem) {
        activeInlineOCRTasks[item.id]?.cancel()
        activeInlineOCRTasks.removeValue(forKey: item.id)
        backgroundVisionIndexer?.cancel(itemID: item.id)
        inlineOCRStates.removeValue(forKey: item.id)
        store.enqueueVisionMetadata(id: item.id, ocrText: nil, qrCodes: [])
    }

    public func deleteClipboardItem(_ item: ClipboardItem) {
        deleteClipboardItems([item])
    }

    /// Removes items with a short undo window (see `undoLastClipboardDeletion()`).
    public func deleteClipboardItems(_ items: [ClipboardItem]) {
        for item in items {
            cancelVisionWork(for: item.id)
        }
        deletions.remove(ids: Set(items.map(\.id)), unpinnedOnly: false)
    }

    public func clearUnpinnedClipboardItems(among ids: Set<UUID>? = nil) {
        for item in store.items where !item.isPinned && (ids?.contains(item.id) ?? true) {
            cancelVisionWork(for: item.id)
        }
        deletions.remove(ids: ids, unpinnedOnly: true)
    }

    public func undoLastClipboardDeletion() {
        deletions.undo()
    }

    private func cancelVisionWork(for id: UUID) {
        activeInlineOCRTasks[id]?.cancel()
        activeInlineOCRTasks.removeValue(forKey: id)
        backgroundVisionIndexer?.cancel(itemID: id)
        inlineOCRStates.removeValue(forKey: id)
    }

    public func analyzeClipboardItem(_ item: ClipboardItem) {
        guard item.kind == .image else { return }
        if item.hasVisionMetadata {
            presentCachedVisionResult(for: item)
            return
        }
        guard let imageURL = store.imageURL(for: item) else { return }
        clipboardPanelController?.hide()
        analyzeAndPresent(imageURL: imageURL, updatingItemID: item.id)
    }

    public func analyzeAndPresent(imageURL: URL, updatingItemID: UUID? = nil) {
        presentVisionPanel(updatingItemID: updatingItemID) { [visionService] in
            try await visionService.analyze(imageURL: imageURL)
        }
    }

    public func analyzeAndPresent(imageData: Data, updatingItemID: UUID? = nil, sourceScreen: NSScreen? = nil) {
        presentVisionPanel(updatingItemID: updatingItemID, sourceScreen: sourceScreen) { [visionService] in
            try await visionService.analyze(imageData: imageData)
        }
    }

    public func analyzeAndPresent(cgImage: CGImage, sourceScreen: NSScreen? = nil) {
        presentVisionPanel(sourceScreen: sourceScreen) { [visionService] in
            try await visionService.analyze(cgImage: cgImage)
        }
    }

    @discardableResult
    public func copyTextToClipboard(_ text: String) -> Bool {
        cancelClipboardTransfer()
        guard monitor.writeText(text, recordInStore: true) else {
            lastStatusMessage = "无法写入剪贴板"
            return false
        }
        lastStatusMessage = "文本已复制"
        clipboardFeedbackToken &+= 1
        return true
    }

    public func pinTextToScreen(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let pin = PinItem(content: .text(trimmed), title: "识别文本")
        pinManager.pin(pin, coordinator: self)
    }

    public func openSettings() {
        openSettings(tab: nil)
    }

    func openSettings(tab: SettingsTab?) {
        cancelClipboardTransfer()
        if let existing = settingsWindowController {
            existing.show(tab: tab)
            return
        }

        let controller = SettingsWindowController(coordinator: self, initialTab: tab ?? .general)
        controller.onClose = { [weak self] in
            self?.settingsWindowController = nil
        }
        settingsWindowController = controller
        controller.show(tab: tab)
    }

    // MARK: - Private Helpers

    private func wireCallbacks() {
        deletions.onDiscard = { files in
            for file in files { ClipboardImageCache.shared.removeImage(for: file) }
        }
        deletions.onFailure = { [weak self] failure in
            let message = switch failure {
            case .deletion: "删除失败，原记录已保留"
            case .undo: "撤销失败"
            case .finalize: "历史记录将在下次启动时清理"
            }
            self?.showHUD(message, systemImage: "exclamationmark.circle")
        }

        hotKeyManager.onAction = { [weak self] action in
            guard let self, !self.isCapturing, !self.isStopping, NSApp.modalWindow == nil else { return }
            switch action {
            case .toggleClipboard:
                self.toggleClipboardHistory()
            case .captureRegion:
                self.startRegionCapture()
            case .pinLatestClipboard:
                self.pinLatestClipboardItem()
            }
        }

        monitor.onNewImageItem = { [weak self] item in
            self?.enqueueBackgroundVisionIfEnabled(for: item)
        }
    }

    private func enqueueBackgroundVisionIfEnabled(for item: ClipboardItem) {
        guard settings.clipboardImageOCRMode == .automaticBackground,
              let imageURL = store.imageURL(for: item) else { return }
        backgroundVisionIndexer?.enqueue(item: item, imageURL: imageURL)
    }

    private func presentVisionPanel(
        updatingItemID: UUID? = nil, sourceScreen: NSScreen? = nil,
        analyze: @escaping VisionResultSession.Analysis
    ) {
        if clipboardPanelController?.isVisible == true {
            clipboardPanelController?.hide(restoreFocus: false)
        }
        if visionPanelController == nil {
            visionPanelController = VisionResultPanelController(coordinator: self)
        }
        visionPanelController?.show(sourceScreen: sourceScreen, analyze: analyze) { [store] result in
            guard let updatingItemID else { return }
            store.enqueueVisionMetadata(
                id: updatingItemID,
                ocrText: result.fullText.isEmpty ? nil : result.fullText,
                qrCodes: result.barcodes.map(\.payload)
            )
        }
    }

    private static let saveFileDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    public func saveImageData(_ data: Data) {
        savePNGWithPanel(data)
    }

    private enum SaveOutcome {
        case saved, cancelled, failed(String)
    }

    public func saveCGImage(_ cgImage: CGImage) {
        saveCGImage(cgImage, completion: nil)
    }

    private func saveCGImage(_ cgImage: CGImage, completion: (@MainActor (SaveOutcome) -> Void)?) {
        let service = captureService
        let encode = Task.detached(priority: .userInitiated) {
            autoreleasepool { service.pngData(from: cgImage) }
        }
        savePNGWithPanel(encode: encode, completion: completion)
    }

    private func savePNGWithPanel(_ data: Data) {
        savePNGWithPanel(encode: Task { data }, completion: nil)
    }

    private func savePNGWithPanel(
        encode: Task<Data?, Never>, completion: (@MainActor (SaveOutcome) -> Void)?
    ) {
        let panel = makePNGSavePanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else {
                encode.cancel()
                completion?(.cancelled)
                return
            }
            Task { @MainActor [weak self] in
                let outcome: SaveOutcome
                if let data = await encode.value {
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            try data.write(to: url, options: .atomic)
                        }.value
                        self?.lastStatusMessage = "已保存到 " + url.lastPathComponent
                        outcome = .saved
                    } catch {
                        outcome = .failed("保存失败：" + error.localizedDescription)
                    }
                } else {
                    outcome = .failed("无法生成 PNG，请重试")
                }
                completion?(outcome)
                if case .failed(let message) = outcome, completion == nil {
                    self?.showHUD(message, systemImage: "exclamationmark.circle")
                }
            }
        }
    }

    private func makePNGSavePanel() -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "SnapClip-\(Self.saveFileDateFormatter.string(from: Date())).png"
        return panel
    }

    private func handleCaptureFailure(_ error: ScreenCaptureError) {
        guard !isStopping else { return }
        if error == .permissionDenied {
            screenAccess.recordCapture(granted: false)
            return
        }
        let alert = NSAlert()
        alert.messageText = "无法截屏"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .informational
        alert.addButton(withTitle: "重新截屏")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { @MainActor [weak self] in self?.startRegionCapture(afterMenuDismissal: true) }
    }

    private static func screenContainingMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
