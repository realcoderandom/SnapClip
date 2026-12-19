import Foundation

/// Wait only for focus to move from SnapClip to the intended app. The pasteboard
/// receipt and target must still be valid when the window server has settled.
@MainActor
public enum ClipboardPaste {
    public enum Focus { case snapClip, target, other }

    public static func perform(
        _ write: ClipboardMonitor.PasteboardWrite,
        focus: () -> Focus,
        canPaste: () -> Bool,
        now: () -> ContinuousClock.Instant = { .now },
        wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        send: () -> Void
    ) async -> Bool {
        let deadline = now() + .milliseconds(350)
        func stillAllowed() -> Bool {
            !Task.isCancelled && now() < deadline && write.isCurrent && canPaste()
        }
        do {
            while stillAllowed() {
                switch focus() {
                case .other:
                    return false
                case .snapClip:
                    try await wait(.milliseconds(25))
                case .target:
                    try await wait(.milliseconds(45))
                    guard stillAllowed(), focus() == .target else { return false }
                    send()
                    return true
                }
            }
        } catch {
            return false
        }
        return false
    }
}
