import AppKit
import SnapClipCore

/// Track the root of a native popup, including SwiftUI menus and the status item.
@MainActor
final class CaptureMenuTracker: NSObject {
    private let hotKeys: HotKeyManager
    private let canCapture: @MainActor () -> Bool
    private var menu: NSMenu?
    private var observer: CFRunLoopObserver?
    private var localMonitor: Any?

    var isTracking: Bool { menu != nil }

    init(hotKeys: HotKeyManager, canCapture: @escaping @MainActor () -> Bool) {
        self.hotKeys = hotKeys
        self.canCapture = canCapture
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(began), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(ended), name: NSMenu.didEndTrackingNotification, object: nil)
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        finishTracking()
    }

    @objc private func began(_ note: Notification) {
        guard menu == nil, let root = note.object as? NSMenu, canCapture() else { return }
        menu = root
        guard hotKeys.beginMenuCapture() else { return }

        // NSMenu handles most keys inside its tracking loop, before local event
        // monitors run. Function keys can also arrive via normal AppKit dispatch.
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeSources.rawValue, true, 0) {
            [weak self] _, _ in
            MainActor.assumeIsolated { self?.checkNextEvent() }
        }
        let mode = CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString)
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, mode)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, self.matches(event) else { return false }
                self.handle(event)
                return true
            }
            return handled ? nil : event
        }
    }

    private func checkNextEvent() {
        // Leave mouse movement, menu navigation and unrelated keys in place.
        guard let next = NSApp.nextEvent(matching: .any, until: nil, inMode: .eventTracking, dequeue: false),
              next.type == .keyDown, matches(next),
              let key = NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .eventTracking, dequeue: true)
        else { return }
        handle(key)
    }

    private func matches(_ event: NSEvent) -> Bool {
        hotKeys.matchesMenuCapture(
            keyCode: UInt32(event.keyCode), modifiers: HotKeyBinding.carbonModifiers(from: event.modifierFlags)
        )
    }

    private func handle(_ event: NSEvent) {
        if !event.isARepeat { hotKeys.onAction?(.captureRegion) }
    }

    @objc private func ended(_ note: Notification) {
        guard let root = note.object as? NSMenu, root === menu else { return }
        finishTracking()
    }

    private func finishTracking() {
        menu = nil
        if let observer { CFRunLoopObserverInvalidate(observer) }
        observer = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        hotKeys.endMenuCapture()
    }

    func dismiss() {
        menu?.cancelTrackingWithoutAnimation()
    }

    func dismissAfterSnapshot() async {
        guard isTracking else { return }
        dismiss()
        // AppKit finishes menu tracking and restores focus after cancellation
        // returns. Only make the overlay key once that nested loop has exited.
        await withCheckedContinuation { continuation in
            RunLoop.main.perform(inModes: [.default]) { continuation.resume() }
        }
    }
}
