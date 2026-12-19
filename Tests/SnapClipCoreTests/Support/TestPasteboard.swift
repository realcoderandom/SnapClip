import AppKit

/// Probe a private board so non-pasteboard cases can still run in restricted sandboxes.
@MainActor
func canWriteTestPasteboard() -> Bool {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    return board.setString("SnapClip test", forType: .string)
}
