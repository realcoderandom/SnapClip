import AppKit
import SnapClipCore

/// Owns a fixed screen region through countdown, one or more takes, and save.
/// A new take replaces the previous file only after it has finished successfully.
@MainActor
final class GIFRecordingSession: NSObject {
    enum Phase { case countdown, starting, recording, finishing, preview, saving }
    enum Outcome { case restore(String?), discard, saved, failed(String) }

    private(set) var phase: Phase = .countdown
    private unowned let coordinator: AppCoordinator
    private let display: CaptureDisplaySession
    private let region: GIFCaptureRegion
    private var recording: GIFRecording?
    private var recorder: GIFRegionRecorder?
    private var controls: GIFRecordingControls?
    private var preview: GIFPreviewPanel?
    private var removeEscape: (@MainActor () -> Void)?
    private var captureTask: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var interruption: String?
    private var closed = false

    init(coordinator: AppCoordinator, display: CaptureDisplaySession, region: GIFCaptureRegion) {
        self.coordinator = coordinator
        self.display = display
        self.region = region
        super.init()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(workspaceUnavailable), name: name, object: nil)
        }
    }

    func begin() {
        guard !closed, phase == .countdown || phase == .preview else { return }
        guard let screen = display.currentScreen else { displayChanged(); return }
        preview?.close()
        preview = nil
        phase = .countdown
        interruption = nil
        controls = GIFRecordingControls(
            region: region, screen: screen,
            shortcut: coordinator.hotKeyManager.activeBinding(for: .captureRegion)?.displayLabel
        ) { [weak self] in self?.captureShortcut() }
        removeEscape = CaptureStartupEscape.install { [weak self] in self?.cancelCountdown() }
        captureTask = Task { [weak self] in
            guard let self else { return }
            do {
                for count in (1...3).reversed() {
                    try Task.checkCancellation()
                    self.controls?.update(.countdown(count))
                    try await Task.sleep(for: .seconds(1))
                }
                try Task.checkCancellation()
                try await self.capture()
            } catch {
                guard !Task.isCancelled, !self.closed else { return }
                let failure = ScreenCaptureError.classify(error)
                if failure == .permissionDenied { self.coordinator.screenAccess.recordCapture(granted: false) }
                let message = failure == .permissionDenied ? L10n.Feedback.screenAccess : Self.errorMessage(error)
                self.recover(message)
            }
        }
    }

    private func capture() async throws {
        guard display.currentScreen != nil else { displayChanged(); return }
        phase = .starting
        controls?.update(.starting)
        let recorder = GIFRegionRecorder(region: region)
        self.recorder = recorder
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            guard let self, self.phase == .starting else { return }
            self.recover(L10n.GIF.failed)
        }
        let result = try await recorder.record(
            displayID: display.displayID, pinnedWindows: coordinator.pinManager.visibleWindowIDs
        ) { [weak self] time in
            guard let self, !Task.isCancelled, self.phase == .starting else { return }
            self.removeEscape?()
            self.removeEscape = nil
            self.phase = .recording
            self.coordinator.releaseSnapshot(for: self)
            self.startTimer(at: time)
        }
        try Task.checkCancellation()
        guard !closed else { return }
        recording = result.recording
        let message = interruption ?? (result.interrupted ? L10n.GIF.interrupted : nil)
        clearCapture()
        showPreview(message)
    }

    private func startTimer(at start: TimeInterval) {
        timer?.cancel()
        timer = Task { [weak self] in
            while let self, !Task.isCancelled, self.phase == .recording {
                let seconds = max(0, ProcessInfo.processInfo.systemUptime - start)
                guard seconds < Double(GIFCaptureRegion.maximumDuration) else {
                    self.stop()
                    return
                }
                self.controls?.update(.recording(Int(seconds)))
                do { try await Task.sleep(for: .seconds(floor(seconds) + 1 - seconds)) } catch { return }
            }
        }
    }

    func captureShortcut() {
        guard !closed else { return }
        switch phase {
        case .countdown, .starting: cancelCountdown()
        case .recording: stop()
        case .preview: preview?.show()
        case .finishing, .saving: break
        }
    }

    private func stop() {
        guard phase == .recording else { return }
        phase = .finishing
        recorder?.stop()
        timer?.cancel()
        controls?.update(.finishing)
    }

    private func cancelCountdown() {
        guard phase == .countdown || phase == .starting else { return }
        recover(nil)
    }

    private func recover(_ message: String?) {
        clearCapture()
        if recording != nil {
            showPreview(message)
        } else if phase == .countdown || phase == .starting {
            end(.restore(message))
        } else {
            end(.failed(message ?? L10n.GIF.failed))
        }
    }

    private func clearCapture() {
        timer?.cancel()
        timer = nil
        recorder?.stop()
        recorder = nil
        captureTask?.cancel()
        captureTask = nil
        removeEscape?()
        removeEscape = nil
        controls?.hide()
        controls = nil
    }

    func displayChanged() {
        guard !closed else { return }
        preview?.state.canRetry = false
        interrupt(L10n.Feedback.displayChanged)
    }

    @objc private func workspaceUnavailable() {
        interrupt(L10n.GIF.interrupted)
    }

    private func interrupt(_ message: String) {
        switch phase {
        case .countdown, .starting: recover(message)
        case .recording:
            interruption = message
            stop()
        case .preview, .saving, .finishing: break
        }
    }

    private func showPreview(_ message: String?) {
        guard let recording, let screen = display.currentScreen ?? NSScreen.main ?? NSScreen.screens.first else {
            end(.failed(L10n.Feedback.displayChanged))
            return
        }
        phase = .preview
        let panel = GIFPreviewPanel(
            recording: recording, screen: screen,
            discard: { [weak self] in
                guard self?.phase == .preview else { return }
                self?.end(.discard)
            },
            retry: { [weak self] in self?.begin() },
            save: { [weak self] in self?.save() }
        )
        panel.state.message = message
        panel.state.canRetry = display.currentScreen != nil
        preview = panel
        panel.show()
    }

    private func save() {
        guard phase == .preview, let preview, let recording else { return }
        phase = .saving
        preview.state.saving = true
        saveTask = Task { [weak self] in
            guard self?.closed == false else { return }
            let url = await preview.chooseDestination()
            guard let self, !self.closed, !Task.isCancelled else { return }
            if let url {
                do {
                    try await recording.save(to: url)
                    guard !self.closed else { return }
                    self.end(.saved)
                    return
                } catch {
                    preview.state.message = Self.errorMessage(error, saving: true)
                }
            }
            self.phase = .preview
            preview.state.saving = false
            self.saveTask = nil
        }
    }

    private static func errorMessage(_ error: Error, saving: Bool = false) -> String {
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace || (error as? POSIXError)?.code == .ENOSPC {
            return L10n.GIF.noSpace
        }
        return saving ? L10n.GIF.saveFailed : L10n.GIF.failed
    }

    private func end(_ outcome: Outcome) {
        guard !closed else { return }
        close()
        coordinator.endGIF(self, outcome: outcome)
    }

    private func close() {
        closed = true
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        clearCapture()
        preview?.close()
        preview = nil
        recording = nil
    }

    func shutdown() async {
        let active = captureTask
        close()
        await active?.value
        await saveTask?.value
    }
}
