import AppKit
import SnapClipCore

@main
@MainActor
struct SnapClipEntryPoint {
    private static let appDelegate = AppDelegate()

    static func main() {
        if VisionRecognitionService.runWorkerIfRequested() { return }
        let app = NSApplication.shared
        app.delegate = appDelegate
        app.run()
    }
}
