import Foundation
import Testing
@testable import SnapClipCore

@Suite("Keyboard actions during clipboard search")
struct ClipboardSearchCommandsTests {
    private let start = ContinuousClock.now
    private let context = ClipboardSearchCommands.Context(query: "note", kind: .text, presentation: 2, revision: 8)

    @Test("When results arrive at the deadline, the app must not paste unexpectedly")
    func deadline() {
        var commands = ClipboardSearchCommands()
        _ = commands.whileSearching(.submitPrimary, context: context, failed: false, now: start)
        #expect(commands.take(for: context, canSubmit: true, now: start + .milliseconds(750)) == nil)
    }

    @Test("Changing query, filter, presentation or history invalidates the intent even if later restored")
    func staleSearch() {
        let changes: [ClipboardSearchCommands.Context] = [
            .init(query: "new", kind: .text, presentation: 2, revision: 8),
            .init(query: "note", kind: .image, presentation: 2, revision: 8),
            .init(query: "note", kind: .text, presentation: 3, revision: 8),
            .init(query: "note", kind: .text, presentation: 2, revision: 9)
        ]
        for changed in changes {
            var commands = ClipboardSearchCommands()
            #expect(commands.whileSearching(.submitPrimary, context: context, failed: false, now: start) == .refresh)
            commands.invalidateIfChanged(changed)
            #expect(commands.take(for: context, canSubmit: true, now: start) == nil)
            #expect(commands.whileSearching(.submitAlternate, context: context, failed: false, now: start) == .refresh)
            #expect(commands.take(for: changed, canSubmit: true, now: start) == nil)
        }
    }

    @Test("Failed or empty results, deletion, a mouse target and Escape never replay a pending submit")
    func rejectedCommands() {
        var commands = ClipboardSearchCommands()
        _ = commands.whileSearching(.submitPrimary, context: context, failed: true)
        #expect(commands.take(for: context, canSubmit: true) == nil)
        _ = commands.whileSearching(.submitPrimary, context: context, failed: false)
        #expect(commands.take(for: context, canSubmit: false) == nil)
        for command in [ClipboardPanelCommand.deleteSelected, .submitDoubleClick(UUID()), .escape] {
            _ = commands.whileSearching(.submitPlainText, context: context, failed: false)
            let decision = commands.whileSearching(command, context: context, failed: false)
            #expect(decision == (command == .escape ? .handleNow : .ignore))
            #expect(commands.take(for: context, canSubmit: true) == nil)
        }
    }
}
