import AppKit
import QuartzCore
import os

/// One display from the trigger through to overlay dismissal. NSScreen objects
/// can change in place, so hold the original geometry separately.
@MainActor
final class CaptureDisplaySession: NSObject {
    private static let signposter = OSSignposter(subsystem: "SnapClip", category: "Capture")
    private let signpostID = signposter.makeSignpostID()
    private var startupInterval: OSSignpostIntervalState?
    let displayID: CGDirectDisplayID
    let scale: CGFloat
    private let frame: CGRect
    private let onDisplayChange: @MainActor () -> Void
    private var removeEscape: (@MainActor () -> Void)?
    private var displayLink: CADisplayLink?
    private var nextFrame: CheckedContinuation<Void, Never>?
    private var refreshTimeout: Task<Void, Never>?
    var task: Task<Void, Never>?

    init(
        screen: NSScreen, displayID: CGDirectDisplayID,
        onCancel: @escaping @MainActor () -> Void,
        onDisplayChange: @escaping @MainActor () -> Void
    ) {
        self.displayID = displayID
        scale = screen.backingScaleFactor
        frame = screen.frame
        self.onDisplayChange = onDisplayChange
        super.init()
        startupInterval = Self.signposter.beginInterval("Capture startup", id: signpostID)
        removeEscape = CaptureStartupEscape.install(onCancel)
        NotificationCenter.default.addObserver(
            self, selector: #selector(validateScreen(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    var currentScreen: NSScreen? {
        NSScreen.screens.first {
            $0.displayID == displayID && $0.frame == frame && $0.backingScaleFactor == scale
        }
    }

    @objc private func validateScreen(_ notification: Notification) {
        if currentScreen == nil { onDisplayChange() }
    }

    /// After orderOut or menu dismissal, give the compositor one refresh.
    /// A direct shortcut with no transient surfaces bypasses this altogether.
    func waitForRefresh(on screen: NSScreen) async {
        await withCheckedContinuation { continuation in
            nextFrame = continuation
            let link = screen.displayLink(target: self, selector: #selector(didRefresh(_:)))
            displayLink = link
            // A sleeping or reconfiguring display may stop delivering frames.
            refreshTimeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                self?.finishWaiting()
            }
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func didRefresh(_ link: CADisplayLink) {
        finishWaiting()
    }

    private func finishWaiting() {
        guard let continuation = nextFrame else { return }
        nextFrame = nil
        refreshTimeout?.cancel()
        refreshTimeout = nil
        displayLink?.invalidate()
        displayLink = nil
        continuation.resume()
    }

    func measureSnapshot<T>(_ capture: @MainActor () async throws -> T) async rethrows -> T {
        let interval = Self.signposter.beginInterval("Capture snapshot", id: signpostID)
        defer { Self.signposter.endInterval("Capture snapshot", interval) }
        return try await capture()
    }

    func releaseStartupEscape() {
        removeEscape?()
        removeEscape = nil
    }

    func finishStartup(overlayReady: Bool) {
        guard let interval = startupInterval else { return }
        startupInterval = nil
        if overlayReady { Self.signposter.emitEvent("Overlay ready", id: signpostID) }
        Self.signposter.endInterval("Capture startup", interval)
        task = nil
    }

    func invalidate() {
        NotificationCenter.default.removeObserver(self)
        task?.cancel()
        finishWaiting()
        releaseStartupEscape()
        finishStartup(overlayReady: false)
    }
}
