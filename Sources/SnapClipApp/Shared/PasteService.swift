import AppKit
@preconcurrency import ApplicationServices
import Carbon.HIToolbox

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
        guard let app, !app.isTerminated, app != NSRunningApplication.current else { return }
        if NSApp.isActive || NSWorkspace.shared.frontmostApplication != app {
            app.activate()
        }
    }

    /// Activates `target` (if needed) and posts ⌘V once it is frontmost.
    /// Returns `false` when Accessibility permission is missing.
    @discardableResult
    func paste(into target: NSRunningApplication?) -> Bool {
        guard canSynthesizePaste else { return false }
        restoreFocus(to: target)

        Task { @MainActor in
            // Give the window server a moment to hand key focus back. Poll briefly in case
            // the target app has to be re-activated.
            for _ in 0..<12 {
                if target == nil || NSWorkspace.shared.frontmostApplication == target {
                    break
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            try? await Task.sleep(for: .milliseconds(45))
            Self.postCommandV()
        }
        return true
    }

    private static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Suppress the user's physically-held modifiers (e.g. ⌥⇧ from the hotkey) so the
        // target receives a clean ⌘V.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        let keyCode = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cgSessionEventTap)
        up?.post(tap: .cgSessionEventTap)
    }
}
