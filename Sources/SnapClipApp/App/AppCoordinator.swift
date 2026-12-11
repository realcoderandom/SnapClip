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
    public let items: [ClipboardItem]
    public let message: String
    let finalizeTask: Task<Void, Never>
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
    public private(set) var clipboardDeletionToken: Int = 0
    /// Bumped when text is copied without closing the panel (e.g. OCR text, QR payload).
    public private(set) var clipboardFeedbackToken: Int = 0
    public private(set) var pendingDeletion: PendingClipboardDeletion?

    private static let undoWindow: Duration = .seconds(8)

    private var clipboardPanelController: ClipboardPanelController?
    private var captureOverlayController: CaptureOverlayController?
    private var isStartingCapture = false
    private var visionPanelController: VisionResultPanelController?
    private var settingsWindowController: SettingsWindowController?
    private var backgroundVisionIndexer: ClipboardVisionIndexer?
    private var activeInlineOCRTasks: [UUID: Task<Void, Never>] = [:]

    public init() {
        let settings = AppSettings()
        let store = ClipboardStore(maxItems: settings.maxHistoryCount)
        let monitor = ClipboardMonitor(store: store, settings: settings)
        let captureService = ScreenCaptureService()
        let visionService = VisionRecognitionService()
        let hotKeyManager = HotKeyManager()
        let pinManager = PinWindowManager()

        self.settings = settings
        self.store = store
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
                self.store.updateVisionMetadata(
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

    public func stop() {
        clipboardPanelController?.hide()
        clipboardPanelController?.releaseCachedResourcesImmediately()
        finalizePendingDeletion()
        store.performDatabaseMaintenance(truncateWAL: true)
        settingsWindowController?.close()
        settingsWindowController = nil
        monitor.stop()
        hotKeyManager.unregisterAll()
        backgroundVisionIndexer?.cancelAll()
        for task in activeInlineOCRTasks.values {
            task.cancel()
        }
        activeInlineOCRTasks.removeAll()
    }

    public func setClipboardImageOCRMode(_ mode: ClipboardImageOCRMode) {
        settings.clipboardImageOCRMode = mode
        if mode == .manual {
            backgroundVisionIndexer?.cancelAll()
        }
    }

    public func updateHotKey(_ binding: HotKeyBinding?, for action: HotKeyAction) {
        settings.setBinding(binding, for: action)
        hotKeyManager.registerDefaults(from: settings)
    }

    public func resetHotKey(for action: HotKeyAction) {
        settings.resetBinding(for: action)
        hotKeyManager.registerDefaults(from: settings)
    }

    public func resetAllHotKeys() {
        settings.resetAllBindings()
        hotKeyManager.registerDefaults(from: settings)
    }

    // MARK: - Actions

    public func toggleClipboardHistory() {
        if clipboardPanelController == nil {
            clipboardPanelController = ClipboardPanelController(coordinator: self)
        }
        clipboardPanelController?.toggle()
    }

    public func startRegionCapture(delayForMenuDismiss: Bool = false) {
        guard !isStartingCapture, captureOverlayController == nil else { return }
        isStartingCapture = true

        let hadVisibleClipboardPanel = clipboardPanelController?.isVisible == true
        clipboardPanelController?.hide()

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isStartingCapture = false }

            if delayForMenuDismiss {
                try? await Task.sleep(for: .milliseconds(160))
            } else if hadVisibleClipboardPanel {
                try? await Task.sleep(for: .milliseconds(45))
            }

            let targetScreen = Self.screenContainingMouse() ?? NSScreen.main ?? NSScreen.screens.first
            guard let screen = targetScreen,
                  let displayID = screen.displayID else {
                self.showAlert(title: "无法截屏", message: ScreenCaptureError.displayNotFound.localizedDescription)
                return
            }

            do {
                let snapshot = try await self.captureService.captureDisplaySnapshot(
                    displayID: displayID,
                    scaleFactor: screen.backingScaleFactor
                )
                let overlay = CaptureOverlayController(
                    screen: screen,
                    snapshot: snapshot,
                    coordinator: self
                )
                self.captureOverlayController = overlay
                overlay.show()
            } catch {
                self.showAlert(title: "截屏需要权限", message: error.localizedDescription)
            }
        }
    }

    public func finishCaptureOverlay() {
        captureOverlayController?.close()
        captureOverlayController = nil
    }

    public func handleCapturedImage(
        _ cgImage: CGImage,
        action: CaptureAction,
        screenRect: CGRect
    ) {
        finishCaptureOverlay()

        switch action {
        case .copy:
            let captureService = self.captureService
            let width = cgImage.width
            let height = cgImage.height
            Task { @MainActor [weak self] in
                let pngData = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        captureService.pngData(from: cgImage)
                    }
                }.value
                guard let self, let pngData else { return }
                let created = await self.monitor.writeImagePNGAsync(
                    pngData,
                    width: width,
                    height: height,
                    recordInStore: true
                )
                if let created {
                    self.enqueueBackgroundVisionIfEnabled(for: created)
                }
                self.lastStatusMessage = "截图已复制到剪贴板"
                self.showHUD("截图已复制到剪贴板", systemImage: "camera.viewfinder")
            }

        case .pin:
            let item = PinItem(
                content: .cgImage(cgImage),
                title: "截屏贴图",
                initialScreenRect: screenRect
            )
            pinManager.pin(item, coordinator: self)
            lastStatusMessage = "已贴图到屏幕"

        case .ocr:
            analyzeAndPresent(cgImage: cgImage)

        case .save:
            saveCGImage(cgImage)
        }
    }

    public func pinLatestClipboardItem() {
        guard let latest = store.items.first else {
            lastStatusMessage = "剪贴板历史为空"
            return
        }
        pinClipboardItem(latest)
    }

    public func pinClipboardItem(_ item: ClipboardItem) {
        switch item.kind {
        case .image:
            guard let data = store.imageData(for: item) else { return }
            let size = CGSize(
                width: CGFloat(item.imageWidth ?? 360),
                height: CGFloat(item.imageHeight ?? 240)
            )
            let pin = PinItem(
                content: .image(data: data, pixelSize: size),
                title: item.previewTitle
            )
            pinManager.pin(pin, coordinator: self)
            lastStatusMessage = "已贴到屏幕"

        case .text, .link:
            guard let text = store.fullTextContent(for: item), !text.isEmpty else { return }
            let pin = PinItem(content: .text(text), title: item.previewTitle)
            pinManager.pin(pin, coordinator: self)
            lastStatusMessage = "已贴到屏幕"
        }
    }

    public func copyClipboardItem(_ item: ClipboardItem) {
        monitor.copyItemToPasteboard(item)
        clipboardPanelController?.hide(restoreFocus: true)
        lastStatusMessage = "已复制到剪贴板"
        showHUD("已复制到剪贴板", systemImage: "doc.on.doc.fill")
    }

    /// Writes the item to the pasteboard, dismisses the panel, returns focus to the
    /// previously active app and synthesises ⌘V. Falls back to copy-only when
    /// Accessibility permission has not been granted.
    public func pasteClipboardItem(_ item: ClipboardItem) {
        monitor.copyItemToPasteboard(item)
        let target = clipboardPanelController?.previousFrontmostApp
        clipboardPanelController?.hide(restoreFocus: true)
        if PasteService.shared.paste(into: target) {
            lastStatusMessage = "已粘贴"
        } else {
            lastStatusMessage = "已复制到剪贴板"
            showHUD("已复制 · 在设置中授权辅助功能后可直接粘贴", systemImage: "doc.on.doc.fill", duration: .milliseconds(2200))
        }
    }

    /// Executes the user's configured Return-key action (or its alternate).
    public func performClipboardReturnAction(_ item: ClipboardItem, alternate: Bool = false) {
        let configured = settings.clipboardReturnAction
        let action = alternate ? configured.alternate : configured
        switch action {
        case .paste: pasteClipboardItem(item)
        case .copy: copyClipboardItem(item)
        }
    }

    /// Writes a plain-text representation (text content, or cached OCR text for images)
    /// and either pastes or copies according to the user's configured Return action.
    public func performClipboardPlainTextAction(_ item: ClipboardItem) {
        let plainText: String?
        switch item.kind {
        case .text, .link:
            plainText = store.fullTextContent(for: item)
        case .image:
            plainText = item.hasOCRText ? store.fullOCRText(for: item) : nil
        }

        guard let text = plainText, !text.isEmpty else {
            performClipboardReturnAction(item)
            return
        }

        monitor.writeText(text, recordInStore: false)
        let target = clipboardPanelController?.previousFrontmostApp
        clipboardPanelController?.hide(restoreFocus: true)
        if settings.clipboardReturnAction == .paste && PasteService.shared.paste(into: target) {
            lastStatusMessage = "已粘贴纯文本"
        } else {
            lastStatusMessage = "已复制纯文本"
            showHUD("已复制纯文本", systemImage: "doc.plaintext")
        }
    }

    public func showHUD(_ message: String, systemImage: String = "checkmark.circle.fill", duration: Duration = .milliseconds(1100)) {
        StatusHUDController.shared.show(message, systemImage: systemImage, duration: duration)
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
        guard item.kind == .image, let data = store.imageData(for: item) else { return }
        clipboardPanelController?.hide(restoreFocus: false)
        savePNGWithPanel(data)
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
            defer { self.activeInlineOCRTasks.removeValue(forKey: itemID) }

            do {
                let result = try await vision.analyze(imageURL: imageURL, priority: .userInitiated)
                guard !Task.isCancelled else { return }

                let trimmedText = result.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalizedText = trimmedText.isEmpty ? nil : result.fullText
                let qrCodes = result.barcodes.map(\.payload)

                self.store.updateVisionMetadata(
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

        let barcodes = item.detectedQRCodes.map { payload in
            DetectedBarcode(payload: payload, symbology: "QR", boundingBox: .zero)
        }
        let result = VisionAnalysisResult(
            fullText: store.fullOCRText(for: item) ?? "",
            textBlocks: [],
            barcodes: barcodes,
            processingTimeMs: 0
        )
        presentVisionPanel(state: .result(result))
    }

    public func clearVisionMetadata(for item: ClipboardItem) {
        activeInlineOCRTasks[item.id]?.cancel()
        activeInlineOCRTasks.removeValue(forKey: item.id)
        backgroundVisionIndexer?.cancel(itemID: item.id)
        inlineOCRStates.removeValue(forKey: item.id)
        store.updateVisionMetadata(id: item.id, ocrText: nil, qrCodes: [])
    }

    public func deleteClipboardItem(_ item: ClipboardItem) {
        deleteClipboardItems([item])
    }

    /// Removes items with a short undo window (see `undoLastClipboardDeletion()`).
    public func deleteClipboardItems(_ items: [ClipboardItem]) {
        for item in items {
            cancelVisionWork(for: item.id)
        }
        let removed = store.remove(ids: Set(items.map(\.id)))
        registerPendingDeletion(removed, message: removed.count == 1 ? "已删除 1 条记录" : "已删除 \(removed.count) 条记录")
    }

    public func clearUnpinnedClipboardItems() {
        for item in store.items where !item.isPinned {
            cancelVisionWork(for: item.id)
        }
        let removed = store.removeUnpinned()
        registerPendingDeletion(removed, message: "已清空 \(removed.count) 条未置顶记录")
    }

    public var canUndoClipboardDeletion: Bool {
        pendingDeletion != nil
    }

    public func undoLastClipboardDeletion() {
        guard let pending = pendingDeletion else { return }
        pendingDeletion = nil
        pending.finalizeTask.cancel()
        store.restore(pending.items)
        clipboardDeletionToken &+= 1
    }

    private func registerPendingDeletion(_ removed: [ClipboardItem], message: String) {
        guard !removed.isEmpty else { return }
        finalizePendingDeletion()
        let token = clipboardDeletionToken &+ 1
        clipboardDeletionToken = token
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.undoWindow)
            guard !Task.isCancelled, let self, self.clipboardDeletionToken == token else { return }
            self.finalizePendingDeletion()
        }
        pendingDeletion = PendingClipboardDeletion(items: removed, message: message, finalizeTask: task)
    }

    private func finalizePendingDeletion() {
        guard let pending = pendingDeletion else { return }
        pendingDeletion = nil
        pending.finalizeTask.cancel()
        for item in pending.items {
            if let fileName = item.imageFileName {
                ClipboardImageCache.shared.removeImage(for: fileName)
            }
        }
        store.discardImageFiles(of: pending.items)
        clipboardDeletionToken &+= 1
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
        presentVisionPanel(state: .loading)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.visionService.analyze(imageURL: imageURL)
                if let updatingItemID {
                    self.store.updateVisionMetadata(
                        id: updatingItemID,
                        ocrText: result.fullText.isEmpty ? nil : result.fullText,
                        qrCodes: result.barcodes.map(\.payload)
                    )
                }
                self.presentVisionPanel(state: .result(result))
            } catch {
                self.presentVisionPanel(state: .failure(error.localizedDescription))
            }
        }
    }

    public func analyzeAndPresent(imageData: Data, updatingItemID: UUID? = nil) {
        presentVisionPanel(state: .loading)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.visionService.analyze(imageData: imageData)
                if let updatingItemID {
                    self.store.updateVisionMetadata(
                        id: updatingItemID,
                        ocrText: result.fullText.isEmpty ? nil : result.fullText,
                        qrCodes: result.barcodes.map(\.payload)
                    )
                }
                self.presentVisionPanel(state: .result(result))
            } catch {
                self.presentVisionPanel(state: .failure(error.localizedDescription))
            }
        }
    }

    public func analyzeAndPresent(cgImage: CGImage) {
        presentVisionPanel(state: .loading)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.visionService.analyze(cgImage: cgImage)
                self.presentVisionPanel(state: .result(result))
            } catch {
                self.presentVisionPanel(state: .failure(error.localizedDescription))
            }
        }
    }

    public func copyTextToClipboard(_ text: String) {
        monitor.writeText(text, recordInStore: true)
        lastStatusMessage = "文本已复制"
        clipboardFeedbackToken &+= 1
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
        hotKeyManager.onAction = { [weak self] action in
            guard let self else { return }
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

    private func presentVisionPanel(state: VisionPanelState) {
        if visionPanelController == nil {
            visionPanelController = VisionResultPanelController(coordinator: self)
        }
        visionPanelController?.show(state: state)
    }

    private static let saveFileDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    public func saveImageData(_ data: Data) {
        savePNGWithPanel(data)
    }

    public func saveCGImage(_ cgImage: CGImage) {
        let captureService = self.captureService
        let encodeTask = Task.detached(priority: .userInitiated) {
            autoreleasepool {
                captureService.pngData(from: cgImage)
            }
        }

        let panel = makePNGSavePanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else {
                encodeTask.cancel()
                return
            }
            Task { @MainActor [weak self] in
                guard let pngData = await encodeTask.value else { return }
                let saved = await Task.detached(priority: .userInitiated) {
                    (try? pngData.write(to: url, options: .atomic)) != nil
                }.value
                if saved {
                    self?.lastStatusMessage = "已保存到 \(url.lastPathComponent)"
                }
            }
        }
    }

    private func savePNGWithPanel(_ data: Data) {
        let panel = makePNGSavePanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                let saved = await Task.detached(priority: .userInitiated) {
                    (try? data.write(to: url, options: .atomic)) != nil
                }.value
                if saved {
                    self?.lastStatusMessage = "已保存到 \(url.lastPathComponent)"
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

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            PermissionsManager.openScreenRecordingSettings()
        }
    }

    private static func screenContainingMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
