import Foundation

public enum ClipboardPanelCommand: Equatable, Sendable {
    case moveUp
    case moveDown
    case jumpTop
    case jumpBottom
    case submitPrimary
    case submitAlternate
    case submitPlainText
    case submitDoubleClick(UUID)
    case escape
    case nextTab
    case previousTab
    case selectQuickSlot(Int)
    case deleteSelected
    case undo
    case toggleDetail
    case toggleQuickLook
    case pinToScreen
    case selectInlineText
    case copyInlineText
    case toggleShortcutsHelp
    case focusSearch
}

/// Only one keyboard action may wait for a search. It belongs to one panel presentation
/// and the exact history revision, query and filter that the user saw.
public struct ClipboardSearchCommands {
    public struct Context: Equatable {
        let query: String
        let kind: ClipboardContentKind?
        let presentation: Int
        let revision: Int

        public init(query: String, kind: ClipboardContentKind?, presentation: Int, revision: Int) {
            self.query = query
            self.kind = kind
            self.presentation = presentation
            self.revision = revision
        }
    }

    public enum Decision { case refresh, handleNow, ignore }

    private var pending: (command: ClipboardPanelCommand, context: Context, deadline: ContinuousClock.Instant)?

    public init() {}

    public var hasPending: Bool { pending != nil }

    public mutating func cancel() { pending = nil }

    public mutating func invalidateIfChanged(_ context: Context) {
        if pending?.context != context { cancel() }
    }

    public mutating func whileSearching(
        _ command: ClipboardPanelCommand, context: Context, failed: Bool, now: ContinuousClock.Instant = .now
    ) -> Decision {
        switch command {
        case .submitPrimary, .submitAlternate, .submitPlainText, .selectQuickSlot,
             .toggleDetail, .toggleQuickLook, .pinToScreen:
            guard pending == nil, !failed else { return .ignore }
            pending = (command, context, now + .milliseconds(750))
            return .refresh
        case .escape, .focusSearch, .nextTab, .previousTab, .toggleShortcutsHelp, .undo:
            cancel()
            return .handleNow
        default:
            // Never replay destructive actions or clicks on a previous result.
            cancel()
            return .ignore
        }
    }

    public mutating func take(
        for context: Context, canSubmit: Bool, now: ContinuousClock.Instant = .now
    ) -> ClipboardPanelCommand? {
        guard let pending else { return nil }
        cancel()
        guard canSubmit, pending.context == context, now < pending.deadline else { return nil }
        return pending.command
    }
}
