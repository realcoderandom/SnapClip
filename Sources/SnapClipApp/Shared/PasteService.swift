import AppKit
@preconcurrency import ApplicationServices
import Carbon.HIToolbox
import SnapClipCore

/// Returns keyboard focus to the app that was frontmost before the clipboard panel
/// appeared, and optionally synthesises ⌘V into it.
@MainActor
final class PasteService {
    static let shared = PasteService()

    private init() {}

    var canSynthesizePaste: Bool {
        AXIsProcessTrusted()
    }

    /// Re-activates `app` if SnapClip itself became active in the meantime.
    func restoreFocus(to app: NSRunningApplication?) {
        guard let app, !app.isTerminated, app != .current,
              NSWorkspace.shared.frontmostApplication == .current else { return }
        app.activate()
    }

    /// Only wait for the transition from our panel back to the original app.
    /// Switching to a third app, changing the pasteboard or reopening the panel aborts it.
    func paste(_ write: ClipboardMonitor.PasteboardWrite, into target: NSRunningApplication?) async -> Bool {
        guard let target, target != .current, target.processIdentifier > 0,
              !target.isTerminated, canSynthesizePaste else { return false }
        let deadline = ContinuousClock.now + .milliseconds(350)
        do {
            while NSWorkspace.shared.frontmostApplication != target {
                guard NSWorkspace.shared.frontmostApplication == .current,
                      !target.isTerminated, write.isCurrent, ContinuousClock.now < deadline else { return false }
                try await Task.sleep(for: .milliseconds(25))
            }
            // Allow the window server to hand off keyboard focus after orderOut.
            try await Task.sleep(for: .milliseconds(45))
        } catch {
            return false
        }

        let source = CGEventSource(stateID: .combinedSessionState)
        // Suppress the user's physically-held modifiers (e.g. ⌥⇧ from the hotkey) so the
        // target receives a clean ⌘V.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        let keyCode = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        guard !Task.isCancelled, canSynthesizePaste, write.isCurrent, !target.isTerminated,
              NSWorkspace.shared.frontmostApplication == target, ContinuousClock.now < deadline else { return false }
        // A last-moment focus change must not redirect the shortcut to a different app.
        down.postToPid(target.processIdentifier)
        up.postToPid(target.processIdentifier)
        return true
    }
}
