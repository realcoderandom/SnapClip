import AppKit
import Observation
import Sparkle

/// Owned by the main app only. The Vision worker bypasses AppCoordinator.
@MainActor
@Observable
final class UpdateManager: NSObject {
    private var controller: SPUStandardUpdaterController?
    @ObservationIgnored var onReminderChange: ((String?) -> Void)?
    private(set) var availableVersion: String? {
        didSet {
            if availableVersion != oldValue { onReminderChange?(availableVersion) }
        }
    }

    var isAvailable: Bool { controller != nil }
    var canCheck: Bool { controller?.updater.canCheckForUpdates == true }

    // Sparkle persists the user's choice and reschedules checks when it changes.
    var automaticallyChecks: Bool {
        get {
            access(keyPath: \.automaticallyChecks)
            return controller?.updater.automaticallyChecksForUpdates == true
        }
        set {
            withMutation(keyPath: \.automaticallyChecks) {
                controller?.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    func start() {
        // A bare SwiftPM executable has neither a feed nor an installable bundle.
        guard controller == nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: self
        )
        do {
            try controller.updater.start()
            self.controller = controller
        } catch {
            NSLog("Unable to start SnapClip updater: %@", error.localizedDescription)
        }
    }

    func checkForUpdates() {
        guard canCheck else { return }
        controller?.checkForUpdates(nil)
    }
}

extension UpdateManager: SPUUpdaterDelegate {
    // Release DMGs have a concrete URL. Xcode can build a universal app or
    // cross-compile, so resolve its placeholder using the running slice.
    func feedURLString(for updater: SPUUpdater) -> String? {
        guard let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              feed.hasSuffix("/appcast-auto.xml") else { return nil }
        #if arch(arm64)
        return feed.replacingOccurrences(of: "appcast-auto.xml", with: "appcast-arm64.xml")
        #else
        return feed.replacingOccurrences(of: "appcast-auto.xml", with: "appcast-x86_64.xml")
        #endif
    }
}

extension UpdateManager: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    // Only an explicit click should open a window, even right after login.
    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !handleShowingUpdate { availableVersion = update.displayVersionString }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        availableVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
