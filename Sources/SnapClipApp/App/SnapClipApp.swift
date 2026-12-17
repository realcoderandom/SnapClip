import AppKit
import SnapClipCore

@main
@MainActor
struct SnapClipEntryPoint {
    private static let appDelegate = AppDelegate()

    static func main() {
        if VisionRecognitionService.runWorkerIfRequested() { return }
        do {
            guard let lock = try AppInstanceLock() else {
                NSLog("SnapClip is already running. Quit it before launching another build.")
                return
            }
            withExtendedLifetime(lock) {
                let app = NSApplication.shared
                app.delegate = appDelegate
                app.run()
            }
        } catch {
            NSLog("Unable to acquire the SnapClip instance lock: %@", error.localizedDescription)
            exit(EXIT_FAILURE)
        }
    }
}
