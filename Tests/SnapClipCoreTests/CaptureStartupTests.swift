import Foundation
import ScreenCaptureKit
import Testing
@testable import SnapClipCore

@Suite("Screenshot startup")
struct CaptureStartupTests {
    @Test("An authorized capture does not prompt again")
    func alreadyAuthorized() {
        var prompts = 0
        let granted = ScreenCaptureService.hasCaptureAccess(
            preflight: { true }, request: { prompts += 1; return false }
        )
        #expect(granted)
        #expect(prompts == 0)
    }

    @Test("Authorization can recover on the initial request or the following permission check",
          arguments: [true, false])
    func newlyAuthorized(requestSucceeds: Bool) {
        var requests = 0
        let granted = ScreenCaptureService.hasCaptureAccess(
            preflight: { requests > 0 },
            request: { requests += 1; return requestSucceeds }
        )
        #expect(granted)
        #expect(requests == 1)
    }

    @Test("A denied capture makes only one authorization request")
    func denied() {
        var prompts = 0
        let granted = ScreenCaptureService.hasCaptureAccess(
            preflight: { false }, request: { prompts += 1; return false }
        )
        #expect(!granted)
        #expect(prompts == 1)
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
