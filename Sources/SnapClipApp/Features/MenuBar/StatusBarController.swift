import AppKit
import Foundation
import SnapClipCore

@MainActor
public final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private unowned let coordinator: AppCoordinator
    private let menu: NSMenu

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.menu = NSMenu()
        super.init()

        configureStatusItem()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        let image = Self.makeStatusBarTemplateIcon()
        button.image = image
        button.toolTip = "SnapClip — 剪贴板 · 截屏 · 贴图 · 端侧识别"
    }

    /// Vector template icon matching SnapClip Minimalist A1 ("Monolith Cut · Tactile Depth").
    /// Drawn in 18×18pt flipped coordinates so macOS renders crisp monochrome glyphs on Light/Dark menu bars.
    private static func makeStatusBarTemplateIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.labelColor.setStroke()

            // Main open-corner rounded frame + top-right snap L-bracket
            let frame = NSBezierPath()
            frame.lineWidth = 1.65
            frame.lineCapStyle = .round
            frame.lineJoinStyle = .round

            // Open-corner rounded rectangle: M 9.6 2.6 H 4.8 C 3.6 2.6 2.6 3.6 2.6 4.8 V 13.2 ... V 8.4
            frame.move(to: NSPoint(x: 9.6, y: 2.6))
            frame.line(to: NSPoint(x: 4.8, y: 2.6))
            frame.curve(
                to: NSPoint(x: 2.6, y: 4.8),
                controlPoint1: NSPoint(x: 3.6, y: 2.6),
                controlPoint2: NSPoint(x: 2.6, y: 3.6)
            )
            frame.line(to: NSPoint(x: 2.6, y: 13.2))
            frame.curve(
                to: NSPoint(x: 4.8, y: 15.4),
                controlPoint1: NSPoint(x: 2.6, y: 14.4),
                controlPoint2: NSPoint(x: 3.6, y: 15.4)
            )
            frame.line(to: NSPoint(x: 13.2, y: 15.4))
            frame.curve(
                to: NSPoint(x: 15.4, y: 13.2),
                controlPoint1: NSPoint(x: 14.4, y: 15.4),
                controlPoint2: NSPoint(x: 15.4, y: 14.4)
            )
            frame.line(to: NSPoint(x: 15.4, y: 8.4))

            // Top-right snap L-bracket: M 12.2 2.6 H 14.2 C 14.9 2.6 15.4 3.1 15.4 3.8 V 5.8
            frame.move(to: NSPoint(x: 12.2, y: 2.6))
            frame.line(to: NSPoint(x: 14.2, y: 2.6))
            frame.curve(
                to: NSPoint(x: 15.4, y: 3.8),
                controlPoint1: NSPoint(x: 14.9, y: 2.6),
                controlPoint2: NSPoint(x: 15.4, y: 3.1)
            )
            frame.line(to: NSPoint(x: 15.4, y: 5.8))
            frame.stroke()

            // Primary snippet bar
            let primaryBar = NSBezierPath()
            primaryBar.lineWidth = 1.7
            primaryBar.lineCapStyle = .round
            primaryBar.move(to: NSPoint(x: 6.0, y: 7.8))
            primaryBar.line(to: NSPoint(x: 11.8, y: 7.8))
            primaryBar.stroke()

            // Secondary subtle snippet bar
            NSColor.labelColor.withAlphaComponent(0.62).setStroke()
            let secondaryBar = NSBezierPath()
            secondaryBar.lineWidth = 1.6
            secondaryBar.lineCapStyle = .round
            secondaryBar.move(to: NSPoint(x: 6.0, y: 10.8))
            secondaryBar.line(to: NSPoint(x: 9.6, y: 10.8))
            secondaryBar.stroke()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SnapClip"
        return image
    }

    public func menuWillOpen(_ menu: NSMenu) {
        // A global capture shortcut can also arrive while this menu is tracking.
        coordinator.dismissStatusMenuForCapture = { [weak menu] in menu?.cancelTrackingWithoutAnimation() }
    }

    public func menuDidClose(_ menu: NSMenu) {
        coordinator.dismissStatusMenuForCapture = nil
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: "SnapClip", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        if coordinator.isCapturing {
            menu.addItem(NSMenuItem(title: "正在截屏…", action: nil, keyEquivalent: ""))
            menu.addItem(.separator())
            addQuitItem()
            return
        }

        menu.addItem(makeItem(
            title: "剪贴板历史  (\(coordinator.store.items.count))",
            shortcutHint: coordinator.hotKeyManager.activeBinding(for: .toggleClipboard)?.displayLabel,
            action: #selector(openClipboard)
        ))
        menu.addItem(makeItem(
            title: "截屏（窗口 / 区域）",
            shortcutHint: coordinator.hotKeyManager.activeBinding(for: .captureRegion)?.displayLabel,
            action: #selector(startCapture)
        ))
        menu.addItem(makeItem(
            title: HotKeyAction.pinLatestClipboard.title,
            shortcutHint: coordinator.hotKeyManager.activeBinding(for: .pinLatestClipboard)?.displayLabel,
            action: #selector(pinLatest)
        ))

        menu.addItem(.separator())

        let activePins = coordinator.pinManager.activePinCount
        let closePinsItem = NSMenuItem(
            title: "关闭所有贴图 (\(activePins))",
            action: activePins > 0 ? #selector(closeAllPins) : nil,
            keyEquivalent: ""
        )
        closePinsItem.target = self
        closePinsItem.isEnabled = activePins > 0
        menu.addItem(closePinsItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "偏好设置…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        addQuitItem()
    }

    private func addQuitItem() {
        let quitItem = NSMenuItem(
            title: "退出 SnapClip",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func makeItem(title: String, shortcutHint: String?, action: Selector) -> NSMenuItem {
        let fullTitle: String
        if let shortcutHint, !shortcutHint.isEmpty {
            fullTitle = "\(title)    \(shortcutHint)"
        } else {
            fullTitle = title
        }
        let item = NSMenuItem(title: fullTitle, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openClipboard() {
        coordinator.toggleClipboardHistory()
    }

    @objc private func startCapture() {
        coordinator.startRegionCapture(afterMenuDismissal: true)
    }

    @objc private func pinLatest() {
        coordinator.pinLatestClipboardItem()
    }

    @objc private func closeAllPins() {
        coordinator.pinManager.closeAll()
    }

    @objc private func openSettings() {
        coordinator.openSettings()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
