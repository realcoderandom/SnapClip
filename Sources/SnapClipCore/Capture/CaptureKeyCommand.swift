import Carbon

/// Both the local responder and temporary Carbon shortcuts use physical key codes.
/// This also provides a local fallback when another app owns a global shortcut.
public enum CaptureKeyCommand: Equatable, Sendable {
    case escape, confirm, pin, ocr, qrCode, save, recordGIF, undo
    case redo, select, selectAll, duplicate, delete, toggleToolbar
    case tool(CaptureAnnotationTool)

    public static let bindings: [(keyCode: Int, modifiers: UInt32, command: CaptureKeyCommand)] = [
        (kVK_Escape, 0, .escape),
        (kVK_Return, 0, .confirm),
        (kVK_ANSI_KeypadEnter, 0, .confirm),
        (kVK_ANSI_P, 0, .pin),
        (kVK_ANSI_O, 0, .ocr),
        (kVK_ANSI_Q, 0, .qrCode),
        (kVK_ANSI_S, 0, .save),
        (kVK_ANSI_G, 0, .recordGIF),
        (kVK_ANSI_Z, UInt32(cmdKey), .undo),
        (kVK_ANSI_1, 0, .tool(.rectangle)),
        (kVK_ANSI_2, 0, .tool(.arrow)),
        (kVK_ANSI_3, 0, .tool(.freehand)),
        (kVK_ANSI_4, 0, .tool(.redact)),
        (kVK_ANSI_5, 0, .tool(.ellipse)),
        (kVK_ANSI_6, 0, .tool(.line)),
        (kVK_ANSI_7, 0, .tool(.text)),
        (kVK_ANSI_T, 0, .tool(.text)),
        (kVK_ANSI_8, 0, .tool(.number)),
        (kVK_ANSI_9, 0, .tool(.highlight)),
        (kVK_ANSI_V, 0, .select),
        (kVK_ANSI_Z, UInt32(cmdKey | shiftKey), .redo),
        (kVK_ANSI_D, UInt32(cmdKey), .duplicate),
        (kVK_ANSI_A, UInt32(cmdKey), .selectAll),
        (kVK_Delete, 0, .delete),
        (kVK_ForwardDelete, 0, .delete),
        (kVK_Tab, 0, .toggleToolbar)
    ]

    public static func match(keyCode: Int, modifiers: UInt32) -> Self? {
        bindings.first { $0.keyCode == keyCode && $0.modifiers == modifiers }?.command
    }
}
