import Foundation
import ScreenCaptureKit
import Testing
@testable import SnapClipCore

@Suite("Screenshot startup")
@MainActor
struct CaptureStartupTests {
    @Test("Shortcut snapshots keep open menus and panels and wait only for dismissed feedback")
    func shortcutWithVisiblePanels() {
        let trigger = CaptureTrigger.shortcut
        #expect(trigger.capturesVisibleUI)
        #expect(!trigger.needsRefresh(menuWasOpen: false, panelsVisible: true, hudVisible: false))
        #expect(!trigger.needsRefresh(menuWasOpen: true, panelsVisible: true, hudVisible: false))
        #expect(!trigger.needsRefresh(menuWasOpen: true, panelsVisible: false, hudVisible: false))
        #expect(trigger.needsRefresh(menuWasOpen: true, panelsVisible: true, hudVisible: true))
        #expect(trigger.needsRefresh(menuWasOpen: false, panelsVisible: true, hudVisible: true))
    }

    @Test("Menu capture and recognition retakes dismiss panels before taking the snapshot")
    func captureFromPanel() {
        for trigger in [CaptureTrigger.menu, .recapture] {
            #expect(!trigger.capturesVisibleUI)
            #expect(trigger.needsRefresh(menuWasOpen: false, panelsVisible: true, hudVisible: false))
            #expect(trigger.needsRefresh(menuWasOpen: true, panelsVisible: false, hudVisible: false))
        }
        #expect(CaptureTrigger.menu.needsRefresh(menuWasOpen: false, panelsVisible: false, hudVisible: false))
    }

    @Test("An authorized capture does not prompt again")
    func alreadyAuthorized() async {
        var checks = 0
        var prompts = 0
        let access = ScreenRecordingAccess(
            preflight: { checks += 1; return true }, request: { prompts += 1; return false }
        )
        #expect(await access.resolve(.capture) == .capture)
        #expect(access.isGranted && !access.offersSettings)
        #expect(checks == 1)
        #expect(prompts == 0)
    }

    @Test("Authorization can recover on the initial request or the following permission check",
          arguments: [true, false])
    func newlyAuthorized(requestSucceeds: Bool) async {
        var requests = 0
        let access = ScreenRecordingAccess(
            preflight: { requests > 0 },
            request: { requests += 1; return requestSucceeds }
        )
        #expect(await access.resolve(.capture) == .capture)
        #expect(access.isGranted && !access.offersSettings)
        #expect(requests == 1)
    }

    @Test("Unconfirmed access ends silently and only an explicit settings click opens System Settings",
          arguments: [ScreenRecordingAccess.Intent.capture, .authorize])
    func denied(_ firstIntent: ScreenRecordingAccess.Intent) async {
        final class Grant { var allowed = false }
        let grant = Grant()
        var prompts = 0
        let access = ScreenRecordingAccess(
            preflight: { grant.allowed }, request: { prompts += 1; return false }
        )
        access.refresh(granted: false)
        #expect(!access.offersSettings)
        #expect(await access.resolve(firstIntent) == .none)
        #expect(access.offersSettings && !access.isGranted)
        #expect(await access.resolve(.capture) == .showHint)
        #expect(await access.resolve(.capture) == .none)
        #expect(await access.resolve(.authorize) == .none)
        #expect(await access.resolve(.openSettings) == .openSettings)
        grant.allowed = true
        #expect(await access.resolve(.capture) == .capture)
        #expect(access.isGranted && !access.offersSettings)
        #expect(await access.resolve(.openSettings) == .none)
        #expect(prompts == 1)
    }

    @Test("Granting from preferences updates the status without taking a screenshot")
    func authorizeOnly() async {
        let access = ScreenRecordingAccess(preflight: { false }, request: { true })
        #expect(await access.resolve(.authorize) == .none)
        #expect(access.isGranted)
    }

    @Test("Concurrent capture and settings actions cannot start a second request")
    func concurrentRequests() async {
        final class Prompt { weak var access: ScreenRecordingAccess? }
        let prompt = Prompt()
        var prompts = 0
        let access = ScreenRecordingAccess(preflight: { false }, request: {
            prompts += 1
            guard prompts == 1, let access = prompt.access else { return false }
            #expect(access.isChecking)
            #expect(await access.resolve(.capture) == .none)
            #expect(await access.resolve(.authorize) == .none)
            #expect(await access.resolve(.openSettings) == .none)
            return true
        })
        prompt.access = access
        #expect(await access.resolve(.capture) == .capture)
        #expect(!access.isChecking)
        #expect(prompts == 1)
    }

    @Test("Cancellation during preflight prevents authorization and capture")
    func cancelled() async {
        var prompts = 0
        let access = ScreenRecordingAccess(preflight: {
            withUnsafeCurrentTask { $0?.cancel() }
            return false
        }, request: { prompts += 1; return true })
        let task = Task { await access.resolve(.capture) }
        #expect(await task.value == .none)
        #expect(!access.isChecking && !access.offersSettings)
        #expect(prompts == 0)
    }

    @Test("A ScreenCaptureKit rejection survives a stale preflight but allows a successful retry")
    func declinedByCapture() async {
        var prompts = 0
        let access = ScreenRecordingAccess(preflight: { true }, request: { prompts += 1; return false })
        #expect(await access.resolve(.capture) == .capture)
        access.recordCapture(granted: false)
        access.refresh(granted: true)
        #expect(access.offersSettings && !access.isGranted)
        #expect(await access.resolve(.capture) == .capture)
        access.recordCapture(granted: true)
        #expect(access.isGranted && !access.offersSettings)
        #expect(prompts == 0)
    }

    @Test("Revoking a previous grant offers settings without starting a new prompt")
    func revoked() async {
        var prompts = 0
        let access = ScreenRecordingAccess(preflight: { false }, request: { prompts += 1; return true })
        access.refresh(granted: true)
        #expect(await access.resolve(.capture) == .showHint)
        #expect(access.offersSettings && !access.isGranted)
        access.refresh(granted: true)
        #expect(access.isGranted && !access.offersSettings)
        #expect(prompts == 0)
    }

    @Test("Only authorization failures direct the user to screen recording settings")
    func failureClassification() {
        func failure(_ code: SCStreamError.Code) -> ScreenCaptureError {
            ScreenCaptureError.classify(NSError(domain: SCStreamErrorDomain, code: code.rawValue))
        }
        #expect(failure(.userDeclined) == .permissionDenied)
        #expect(failure(.noDisplayList) == .displayNotFound)
        #expect(failure(.noCaptureSource) == .displayNotFound)
        #expect(failure(.failedToStart) == .captureFailed)
        #expect(ScreenCaptureError.classify(ScreenCaptureError.displayNotFound) == .displayNotFound)
        let unrelated = NSError(domain: "unrelated", code: SCStreamError.Code.userDeclined.rawValue)
        #expect(ScreenCaptureError.classify(unrelated) == .captureFailed)
    }
}
