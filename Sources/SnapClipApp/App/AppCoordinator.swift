import AppKit
import Foundation
import Observation
import SnapClipCore
import SwiftUI

private struct ClipboardRecognitionKey: Hashable {
    let id: UUID
    let mode: VisionRecognitionMode
}

enum ClipboardRecognitionState: Equatable, Sendable {
    case idle
    case recognizing
    case empty
    case failed(String)
}

public struct PendingClipboardDeletion {
    let batch: ClipboardDeletionBatch
    var isClear: Bool { batch.isClear }
    public var message: String {
        L10n.Feedback.deletion(count: batch.count, isClear: isClear)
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
    let updates = UpdateManager()

    public private(set) var lastStatusMessage: String?
    private var inlineStates: [ClipboardRecognitionKey: ClipboardRecognitionState] = [:]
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
    @ObservationIgnored private(set) var gifSession: GIFRecordingSession?
    @ObservationIgnored private var screenAccessTask: Task<Void, Never>?
    @ObservationIgnored private var captureMenus: CaptureMenuTracker?
    @ObservationIgnored private var isStopping = false
    var isCapturing: Bool { captureSession != nil }
    private var visionPanelController: VisionResultPanelController?
    private var settingsWindowController: SettingsWindowController?
    private var backgroundVisionIndexer: ClipboardVisionIndexer?
    @ObservationIgnored private var inlineTasks: [ClipboardRecognitionKey: Task<Void, Never>] = [:]

    public init() {
        let settings = AppSettings(hasExistingHistory: ClipboardStore.hasStoredHistory())
        let store = ClipboardStore(maxItems: settings.maxHistoryCount, loadInBackground: true, usePagedSummaries: true)
        let monitor = ClipboardMonitor(store: store, settings: settings)
        let captureService = ScreenCaptureService()
        let visionService = VisionRecognitionService(workerExecutable: Bundle.main.executableURL)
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
                let indexText = self.inlineState(for: itemID, mode: .text) == .idle
                let indexQR = self.inlineState(for: itemID, mode: .qrCode) == .idle
                self.store.enqueueMissingVisionMetadata(
                    id: itemID,
                    ocrText: indexText && !trimmedText.isEmpty ? result.fullText : nil,
                    qrCodes: indexQR ? result.barcodes.map(\.payload) : []
                )
            }
        )

        wireCallbacks()
    }

    public func start() {
        Task(priority: .utility) { await GIFRecording.cleanUpExpiredFiles() }
        monitor.start()
        hotKeyManager.registerDefaults(from: settings)
        captureMenus = CaptureMenuTracker(hotKeys: hotKeyManager) { [weak self] in
            self?.isCapturing == false && NSApp.modalWindow == nil
        }
        updates.start()
    }

    public func stop() async {
        isStopping = true
        captureMenus?.stop()
        captureMenus = nil
        await gifSession?.shutdown()
        gifSession = nil
        pinManager.closeAll()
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
        for task in inlineTasks.values {
            task.cancel()
        }
        inlineTasks.removeAll()
        await deletions.finish()
    }

    public func setClipboardImageOCRMode(_ mode: ClipboardImageOCRMode) {
        settings.clipboardImageOCRMode = mode
        if mode == .manual {
            backgroundVisionIndexer?.cancelAll()
        }
    }

    func setPinLiveTextEnabled(_ enabled: Bool) {
        settings.pinLiveTextEnabled = enabled
        pinManager.updateLiveTextPreference()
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

    public func startRegionCapture(from trigger: CaptureTrigger) {
        resolveScreenAccess(.capture, trigger: trigger)
    }

    func resolveScreenAccess(_ intent: ScreenRecordingAccess.Intent, trigger: CaptureTrigger = .menu) {
        guard !isCapturing, screenAccessTask == nil, !isStopping, NSApp.modalWindow == nil else { return }
        let tracking = !trigger.capturesVisibleUI && captureMenus?.isTracking == true
        let menuWindows = tracking ? NSApp.windows.filter(\.isVisible).map { ($0, $0.windowNumber) } : []
        if tracking { captureMenus?.dismiss() }
        screenAccessTask = Task { @MainActor [weak self, screenAccess] in
            let action = await screenAccess.resolve(intent)
            guard let self, !Task.isCancelled else { return }
            self.screenAccessTask = nil
            guard !self.isStopping, !self.isCapturing, NSApp.modalWindow == nil else { return }
            switch action {
            case .none: return
            case .showHint:
                self.showHUD(L10n.Feedback.screenAccess, systemImage: "lock", duration: .seconds(2))
            case .openSettings:
                self.screenSettingsUnavailable = !PermissionsManager.openScreenRecordingSettings()
                if self.screenSettingsUnavailable { self.openSettings(tab: .permissions) }
            case .capture:
                self.beginRegionCapture(from: trigger, menuWasOpen: tracking, menuWindows: menuWindows)
            }
        }
    }

    private func beginRegionCapture(from trigger: CaptureTrigger, menuWasOpen: Bool, menuWindows: [(NSWindow, Int)]) {
        guard let screen = Self.screenContainingMouse() ?? NSScreen.main ?? NSScreen.screens.first,
              let displayID = screen.displayID else {
            handleCaptureFailure(.displayNotFound)
            return
        }
        let session = CaptureDisplaySession(
            screen: screen, displayID: displayID,
            onCancel: { [weak self] in self?.finishCaptureOverlay() },
            onDisplayChange: { [weak self] in
                if let recording = self?.gifSession {
                    recording.displayChanged()
                    return
                }
                self?.finishCaptureOverlay()
                self?.showHUD(L10n.Feedback.displayChanged, systemImage: "display")
            }
        )
        captureSession = session

        let menuOpen = captureMenus?.isTracking == true
        let needsRefresh = trigger.needsRefresh(
            menuWasOpen: menuWasOpen || menuOpen,
            panelsVisible: clipboardPanelController?.isVisible == true || visionPanelController?.isVisible == true,
            hudVisible: StatusHUDController.shared.isVisible
        )
        let visible = menuWindows + (needsRefresh ? NSApp.windows.filter(\.isVisible).map { ($0, $0.windowNumber) } : [])
        cancelClipboardTransfer()
        if !trigger.capturesVisibleUI {
            captureMenus?.dismiss()
            dismissCapturePanels()
        }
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
                        excludingWindowIDs: excluded,
                        includingMenus: trigger.capturesVisibleUI && menuOpen
                    )
                }
                guard !Task.isCancelled, self.captureSession === session else { return }
                self.screenAccess.recordCapture(granted: true)
                if trigger.capturesVisibleUI && menuOpen {
                    await self.captureMenus?.dismissAfterSnapshot()
                    guard !Task.isCancelled, self.captureSession === session else { return }
                }
                guard let screen = session.currentScreen else { throw ScreenCaptureError.displayNotFound }
                session.releaseStartupEscape()
                let overlay = CaptureOverlayController(
                    screen: screen,
                    snapshot: snapshot,
                    coordinator: self
                )
                self.captureOverlayController = overlay
                overlay.show()
                // The frozen frame now covers the live panels. Release their input monitors
                // without restoring focus to the previous app or flashing the desktop.
                if trigger.capturesVisibleUI { self.dismissCapturePanels() }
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

    private func dismissCapturePanels() {
        if clipboardPanelController?.isVisible == true {
            clipboardPanelController?.hide(restoreFocus: false)
        }
        visionPanelController?.hide()
    }

    func beginGIFRecording(_ region: GIFCaptureRegion, from overlay: CaptureOverlayController) {
        guard !isStopping, gifSession == nil, captureOverlayController === overlay,
              let display = captureSession, display.currentScreen != nil else { return }
        let session = GIFRecordingSession(coordinator: self, display: display, region: region)
        gifSession = session
        overlay.hideForRecording()
        session.begin()
    }

    func releaseSnapshot(for recording: GIFRecordingSession) {
        guard gifSession === recording else { return }
        captureOverlayController?.close()
        captureOverlayController = nil
    }

    func endGIF(_ recording: GIFRecordingSession, outcome: GIFRecordingSession.Outcome) {
        guard gifSession === recording else { return }
        gifSession = nil
        let screen = captureSession?.currentScreen
        if case .restore(let message) = outcome, screen != nil, let overlay = captureOverlayController {
            overlay.restoreAfterRecording(message)
            return
        }
        finishCaptureOverlay()
        switch outcome {
        case .saved:
            lastStatusMessage = L10n.GIF.saved
            showHUD(L10n.GIF.saved, sourceScreen: screen)
        case .failed(let message), .restore(.some(let message)):
            showHUD(message, systemImage: "exclamationmark.circle", sourceScreen: screen)
        case .discard, .restore(nil): break
        }
    }

    public func finishCaptureOverlay() {
        guard gifSession == nil else { return }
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
                resumeEditing(L10n.Common.copyFailed)
                return
            }
            switch publishImagePNG(pngData, width: width, height: height, ticket: ticket) {
            case .written:
                finishCaptureOverlay()
                lastStatusMessage = L10n.Feedback.screenshotCopied
                showHUD(L10n.Feedback.screenshotCopied, systemImage: "camera.viewfinder", sourceScreen: overlay.screen)
            case .superseded: resumeEditing(L10n.Feedback.clipboardChanged)
            case .failed: resumeEditing(L10n.Common.copyFailed)
            }
        case .pin(let cgImage, let screenRect):
            finishCaptureOverlay()
            let item = PinItem(content: .cgImage(cgImage), title: L10n.Feedback.screenshotPin, initialScreenRect: screenRect)
            pinManager.pin(item, coordinator: self)
            lastStatusMessage = L10n.Common.pinnedToScreen
        case .ocr(let cgImage):
            finishCaptureOverlay()
            analyzeAndPresent(cgImage: cgImage, sourceScreen: overlay.screen, mode: .text)
        case .qrCode(let cgImage):
            finishCaptureOverlay()
            analyzeAndPresent(cgImage: cgImage, sourceScreen: overlay.screen, mode: .qrCode)
        case .save(let cgImage):
            saveCGImage(cgImage) { [weak self, weak overlay] outcome in
                guard let self, let overlay, self.captureOverlayController === overlay else { return }
                switch outcome {
                case .saved:
                    self.finishCaptureOverlay()
                    self.showHUD(L10n.Feedback.screenshotSaved, sourceScreen: overlay.screen)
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
                self?.showHUD(L10n.Feedback.imageNotSaved, systemImage: "exclamationmark.circle")
            }
        }
    }

    public func pinClipboardItem(_ item: ClipboardItem, onResult: @escaping @MainActor (Bool, String) -> Void) {
        Task { @MainActor in
            let content: PinContent
            switch item.kind {
            case .image:
                guard let data = await store.loadImageData(for: item) else {
                    onResult(false, L10n.Feedback.unreadableItem)
                    return
                }
                let size = CGSize(width: item.imageWidth ?? 360, height: item.imageHeight ?? 240)
                content = .image(data: data, pixelSize: size)
            case .text, .link:
                guard let text = await store.loadText(for: item), !text.isEmpty else {
                    onResult(false, L10n.Feedback.unreadableItem)
                    return
                }
                content = .text(text)
            }
            pinManager.pin(PinItem(content: content, title: item.previewTitle), coordinator: self)
            lastStatusMessage = L10n.Common.pinnedToScreen
            onResult(true, L10n.Common.pinnedToScreen)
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
                lastStatusMessage = L10n.Feedback.textCopied
                clipboardFeedbackToken &+= 1
            }
            onResult(written ? L10n.Feedback.recognizedTextCopied : L10n.Feedback.transferFailed)
        }
    }

    /// Row actions leave the panel and the active search intact.
    func copyInPanel(
        _ item: ClipboardItem, selection: ClipboardInlineText.Selection?,
        onResult: @escaping @MainActor (Bool) -> Void
    ) {
        transfer(item, action: .copy, selection: selection, inlineResult: onResult)
    }

    private func transfer(
        _ item: ClipboardItem, action: ClipboardReturnAction, plainText: Bool = false,
        selection: ClipboardInlineText.Selection? = nil,
        inlineResult: (@MainActor (Bool) -> Void)? = nil
    ) {
        cancelClipboardTransfer()
        let target = clipboardPanelController?.previousFrontmostApp
        let ticket = monitor.beginCopy()
        clipboardTransfer = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                // A newer transfer may already own the task slot.
                if !Task.isCancelled { self.clipboardTransfer = nil }
            }
            guard let write = await self.monitor.writeHistoryItem(
                item, plainText: plainText, ticket: ticket, selection: selection
            ) else {
                guard !Task.isCancelled else { return }
                if let inlineResult { inlineResult(false); return }
                self.showHUD(L10n.Feedback.transferFailed, systemImage: "exclamationmark.circle")
                return
            }
            guard !Task.isCancelled, write.isCurrent else { return }
            if let inlineResult {
                self.lastStatusMessage = L10n.Common.copiedToClipboard
                self.clipboardFeedbackToken &+= 1
                inlineResult(true)
                return
            }
            self.clipboardPanelController?.dismissAfterTransfer()
            if action == .paste, await PasteService.shared.paste(write, into: target) {
                self.lastStatusMessage = plainText ? L10n.Feedback.plainTextPasted : L10n.Feedback.pasted
            } else {
                guard !Task.isCancelled, write.isCurrent else { return }
                if action == .paste { self.refreshPastePermission() }
                self.lastStatusMessage = plainText ? L10n.Feedback.plainTextCopied : L10n.Common.copiedToClipboard
                self.showHUD(plainText ? L10n.Feedback.plainTextCopied : L10n.Common.copied, systemImage: "doc.on.doc.fill")
            }
        }
    }

    public func copyClipboardItem(_ item: ClipboardItem) {
        transfer(item, action: .copy)
    }

    public func pasteClipboardItem(_ item: ClipboardItem) {
        transfer(item, action: .paste)
    }

    public func performClipboardReturnAction(
        _ item: ClipboardItem, alternate: Bool = false, selection: ClipboardInlineText.Selection? = nil
    ) {
        let action = permissions.clipboardAction(
            settings.clipboardReturnAction, alternate: alternate, hasTarget: hasPasteTarget
        )
        transfer(item, action: action, selection: selection)
    }

    public func performClipboardPlainTextAction(_ item: ClipboardItem, selection: ClipboardInlineText.Selection? = nil) {
        guard item.canSubmitText else { return }
        transfer(item, action: effectiveClipboardReturnAction, plainText: true, selection: selection)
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

    func inlineState(for itemID: UUID, mode: VisionRecognitionMode) -> ClipboardRecognitionState {
        inlineStates[ClipboardRecognitionKey(id: itemID, mode: mode)] ?? .idle
    }

    func recognizeClipboardItemInline(_ item: ClipboardItem, mode: VisionRecognitionMode) {
        let key = ClipboardRecognitionKey(id: item.id, mode: mode)
        guard item.kind == .image, inlineTasks[key] == nil else { return }
        guard let imageURL = store.imageURL(for: item),
              FileManager.default.fileExists(atPath: imageURL.path) else {
            inlineStates[key] = .failed(L10n.Feedback.missingImage)
            return
        }

        // An opt-in index job may still supply the other kind of metadata.
        inlineStates[key] = .recognizing
        inlineTasks[key] = Task { @MainActor [weak self, visionService] in
            defer {
                // A cancelled request may finish after a new one has taken the same slot.
                if !Task.isCancelled { self?.inlineTasks.removeValue(forKey: key) }
            }
            do {
                let result = try await visionService.analyze(imageURL: imageURL, mode: mode)
                guard let self, !Task.isCancelled else { return }
                let saved = switch mode {
                case .text:
                    await store.replaceOCRText(id: key.id, text: result.isEmpty ? nil : result.fullText)
                case .qrCode:
                    await store.replaceQRCodes(id: key.id, codes: result.barcodes.map(\.payload))
                }
                guard !Task.isCancelled else { return }
                if saved {
                    inlineStates[key] = result.isEmpty ? .empty : nil
                } else {
                    inlineStates[key] = .failed(L10n.Clipboard.resultsUpdateFailed)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.inlineStates[key] = .failed(error.localizedDescription)
            }
        }
    }

    func clearVisionMetadata(for item: ClipboardItem, mode: VisionRecognitionMode) async -> Bool {
        cancelVisionWork(for: item.id, mode: mode)
        return switch mode {
        case .text: await store.replaceOCRText(id: item.id, text: nil)
        case .qrCode: await store.replaceQRCodes(id: item.id, codes: [])
        }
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

    private func cancelVisionWork(for id: UUID, mode: VisionRecognitionMode? = nil) {
        backgroundVisionIndexer?.cancel(itemID: id)
        for target in [VisionRecognitionMode.text, .qrCode] where mode == nil || target == mode {
            let key = ClipboardRecognitionKey(id: id, mode: target)
            inlineTasks.removeValue(forKey: key)?.cancel()
            inlineStates.removeValue(forKey: key)
        }
    }

    func analyzeAndPresent(imageData: Data, sourceScreen: NSScreen?, mode: VisionRecognitionMode) {
        presentVisionPanel(sourceScreen: sourceScreen, mode: mode) { [visionService] in
            try await visionService.analyze(imageData: imageData, mode: mode)
        }
    }

    func analyzeAndPresent(cgImage: CGImage, sourceScreen: NSScreen?, mode: VisionRecognitionMode) {
        presentVisionPanel(sourceScreen: sourceScreen, mode: mode) { [visionService] in
            try await visionService.analyze(cgImage: cgImage, mode: mode)
        }
    }

    @discardableResult
    public func copyTextToClipboard(_ text: String) -> Bool {
        cancelClipboardTransfer()
        guard monitor.writeText(text, recordInStore: true) else {
            lastStatusMessage = L10n.Feedback.clipboardWriteFailed
            return false
        }
        lastStatusMessage = L10n.Feedback.textCopied
        clipboardFeedbackToken &+= 1
        return true
    }

    public func pinTextToScreen(_ text: String) {
        guard !text.allSatisfy(\.isWhitespace) else { return }
        let pin = PinItem(content: .text(text), title: L10n.Feedback.recognizedText)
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
            case .deletion: L10n.Feedback.deleteFailed
            case .undo: L10n.Feedback.undoFailed
            case .finalize: L10n.Feedback.cleanup
            }
            self?.showHUD(message, systemImage: "exclamationmark.circle")
        }

        hotKeyManager.onAction = { [weak self] action in
            guard let self, !self.isStopping else { return }
            if action == .captureRegion, let session = self.gifSession {
                session.captureShortcut()
                return
            }
            guard !self.isCapturing, NSApp.modalWindow == nil else { return }
            switch action {
            case .toggleClipboard:
                self.toggleClipboardHistory()
            case .captureRegion:
                self.startRegionCapture(from: .shortcut)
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
        sourceScreen: NSScreen? = nil, mode: VisionRecognitionMode,
        analyze: @escaping VisionResultSession.Analysis
    ) {
        if clipboardPanelController?.isVisible == true {
            clipboardPanelController?.hide(restoreFocus: false)
        }
        if visionPanelController == nil {
            visionPanelController = VisionResultPanelController(coordinator: self)
        }
        visionPanelController?.show(sourceScreen: sourceScreen, mode: mode, analyze: analyze)
    }

    static let saveFileDateFormatter: DateFormatter = {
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
                        self?.lastStatusMessage = L10n.Feedback.saved(to: url.lastPathComponent)
                        outcome = .saved
                    } catch {
                        outcome = .failed(L10n.Feedback.saveFailed(error.localizedDescription))
                    }
                } else {
                    outcome = .failed(L10n.Feedback.pngFailed)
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
        alert.messageText = L10n.Feedback.cannotCapture
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.Feedback.recapture)
        alert.addButton(withTitle: L10n.Common.cancel)
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { @MainActor [weak self] in self?.startRegionCapture(from: .menu) }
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
