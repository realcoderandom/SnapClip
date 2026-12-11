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

    /// Vector template icon matching SnapClip Option A ("Viewfinder & Clip").
    /// Drawn in 18×18pt flipped coordinates so macOS renders crisp monochrome glyphs on Light/Dark menu bars.
    private static func makeStatusBarTemplateIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            // Four rounded viewfinder corner brackets (2.0 ... 16.0)
            let brackets = NSBezierPath()
            brackets.lineWidth = 1.45
            brackets.lineCapStyle = .round
            brackets.lineJoinStyle = .round

            // Top-Left
            brackets.move(to: NSPoint(x: 2.0, y: 5.4))
            brackets.line(to: NSPoint(x: 2.0, y: 3.4))
            brackets.curve(
                to: NSPoint(x: 3.4, y: 2.0),
                controlPoint1: NSPoint(x: 2.0, y: 2.45),
                controlPoint2: NSPoint(x: 2.45, y: 2.0)
            )
            brackets.line(to: NSPoint(x: 5.4, y: 2.0))

            // Top-Right
            brackets.move(to: NSPoint(x: 12.6, y: 2.0))
            brackets.line(to: NSPoint(x: 14.6, y: 2.0))
            brackets.curve(
                to: NSPoint(x: 16.0, y: 3.4),
                controlPoint1: NSPoint(x: 15.55, y: 2.0),
                controlPoint2: NSPoint(x: 16.0, y: 2.45)
            )
            brackets.line(to: NSPoint(x: 16.0, y: 5.4))

            // Bottom-Left
            brackets.move(to: NSPoint(x: 2.0, y: 12.6))
            brackets.line(to: NSPoint(x: 2.0, y: 14.6))
            brackets.curve(
                to: NSPoint(x: 3.4, y: 16.0),
                controlPoint1: NSPoint(x: 2.0, y: 15.55),
                controlPoint2: NSPoint(x: 2.45, y: 16.0)
            )
            brackets.line(to: NSPoint(x: 5.4, y: 16.0))

            // Bottom-Right
            brackets.move(to: NSPoint(x: 12.6, y: 16.0))
            brackets.line(to: NSPoint(x: 14.6, y: 16.0))
            brackets.curve(
                to: NSPoint(x: 16.0, y: 14.6),
                controlPoint1: NSPoint(x: 15.55, y: 16.0),
                controlPoint2: NSPoint(x: 16.0, y: 15.55)
            )
            brackets.line(to: NSPoint(x: 16.0, y: 12.6))

            brackets.stroke()

            // Central clipboard card silhouette
            let cardRect = NSRect(x: 5.4, y: 4.8, width: 7.2, height: 8.8)
            let card = NSBezierPath(roundedRect: cardRect, xRadius: 1.7, yRadius: 1.7)
            card.lineWidth = 1.45
            card.stroke()

            // Top sleek clasp pill
            let claspRect = NSRect(x: 7.1, y: 3.85, width: 3.8, height: 1.9)
            let clasp = NSBezierPath(roundedRect: claspRect, xRadius: 0.95, yRadius: 0.95)
            clasp.fill()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SnapClip"
        return image
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: "SnapClip", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        menu.addItem(makeItem(
            title: "剪贴板历史  (\(coordinator.store.items.count))",
            shortcutHint: coordinator.settings.binding(for: .toggleClipboard)?.displayLabel,
            action: #selector(openClipboard)
        ))
        menu.addItem(makeItem(
            title: "截屏（窗口 / 区域）",
            shortcutHint: coordinator.settings.binding(for: .captureRegion)?.displayLabel,
            action: #selector(startCapture)
        ))
        menu.addItem(makeItem(
            title: "贴图最新剪贴板",
            shortcutHint: coordinator.settings.binding(for: .pinLatestClipboard)?.displayLabel,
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
        coordinator.startRegionCapture(delayForMenuDismiss: true)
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
