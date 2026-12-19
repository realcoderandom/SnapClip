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
        return await ClipboardPaste.perform(write) {
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost == target { return .target }
            return frontmost == .current ? .snapClip : .other
        } canPaste: {
            canSynthesizePaste && !target.isTerminated
        } send: {
            // A last-moment focus change must not redirect the shortcut to a different app.
            down.postToPid(target.processIdentifier)
            up.postToPid(target.processIdentifier)
        }
    }
}
