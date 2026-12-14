import Carbon

/// Both the local responder and temporary Carbon shortcuts use physical key codes.
/// This also provides a local fallback when another app owns a global shortcut.
public enum CaptureKeyCommand: Equatable, Sendable {
    case escape, confirm, pin, ocr, qrCode, save, undo
    case tool(CaptureAnnotationTool)

    public static let bindings: [(keyCode: Int, modifiers: UInt32, command: CaptureKeyCommand)] = [
        (kVK_Escape, 0, .escape),
        (kVK_Return, 0, .confirm),
        (kVK_ANSI_KeypadEnter, 0, .confirm),
        (kVK_ANSI_P, 0, .pin),
        (kVK_ANSI_O, 0, .ocr),
        (kVK_ANSI_Q, 0, .qrCode),
        (kVK_ANSI_S, 0, .save),
        (kVK_ANSI_Z, UInt32(cmdKey), .undo),
        (kVK_ANSI_1, 0, .tool(.rectangle)),
        (kVK_ANSI_2, 0, .tool(.arrow)),
        (kVK_ANSI_3, 0, .tool(.freehand)),
        (kVK_ANSI_4, 0, .tool(.redact))
    ]

    public static func match(keyCode: Int, modifiers: UInt32) -> Self? {
        bindings.first { $0.keyCode == keyCode && $0.modifiers == modifiers }?.command
    }
}
