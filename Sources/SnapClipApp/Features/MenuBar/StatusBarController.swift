import AppKit
import Foundation
import SnapClipCore

@MainActor
public final class StatusBarController: NSObject, NSMenuDelegate, NSMenuItemValidation {
    private let statusItem: NSStatusItem
    private unowned let coordinator: AppCoordinator
    private let menu: NSMenu
    private var tracking = false
    private weak var highlightedRow: NSMenuItem?
    private var thumbnailTasks: [Task<Void, Never>] = []
    private let detailPreview = StatusMenuPreview()

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.menu = NSMenu()
        super.init()

        configureStatusItem(availableVersion: coordinator.updates.availableVersion)
        coordinator.updates.onReminderChange = { [weak self] version in
            self?.configureStatusItem(availableVersion: version)
        }
        menu.delegate = self
        statusItem.menu = menu
    }

    private func configureStatusItem(availableVersion: String?) {
        guard let button = statusItem.button else { return }
        let reminder = availableVersion.map(L10n.Menu.updateAvailable)
        let image = Self.makeStatusBarTemplateIcon(hasUpdate: reminder != nil)
        image.accessibilityDescription = reminder ?? "SnapClip"
        button.image = image
        button.toolTip = reminder ?? L10n.Menu.toolTip
    }

    /// The small monochrome S leaves a clear gap at each capture corner.
    private static func makeStatusBarTemplateIcon(hasUpdate: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            let corners = NSBezierPath()
            corners.lineWidth = 1.85
            corners.lineCapStyle = .round

            let ribbon = NSBezierPath()
            ribbon.move(to: NSPoint(x: 11.75, y: 4.35))

            // A half turn repeats the same bend and corner at the opposite end.
            for rotated in [false, true] {
                func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                    rotated ? NSPoint(x: size.width - x, y: size.height - y) : NSPoint(x: x, y: y)
                }

                if rotated || !hasUpdate {
                    corners.move(to: point(13.8, 2))
                    corners.line(to: point(14.6, 2))
                    corners.curve(to: point(16, 3.4), controlPoint1: point(15.5, 2), controlPoint2: point(16, 2.5))
                    corners.line(to: point(16, 4.2))
                }

                ribbon.curve(to: point(12, 3.5), controlPoint1: point(12.15, 4.18), controlPoint2: point(12.24, 3.83))
                ribbon.line(to: point(11.2, 2.7))
                ribbon.curve(to: point(9.7, 2.45), controlPoint1: point(10.73, 2.25), controlPoint2: point(10.28, 2.2))
                ribbon.line(to: point(4.9, 4.35))
                ribbon.curve(to: point(4, 6.4), controlPoint1: point(4.16, 4.67), controlPoint2: point(4, 5.07))
                ribbon.curve(to: point(4.95, 8.4), controlPoint1: point(4, 7.6), controlPoint2: point(4.2, 8.08))
                ribbon.line(to: point(11.3, 11.2))
                ribbon.curve(to: point(11.3, 11.6), controlPoint1: point(11.52, 11.31), controlPoint2: point(11.52, 11.5))
                ribbon.line(to: point(6.25, 13.65))
            }
            ribbon.close()

            NSColor.black.setFill()
            NSColor.black.setStroke()
            ribbon.fill()
            corners.stroke()
            if hasUpdate {
                NSBezierPath(ovalIn: NSRect(x: 13, y: 0.5, width: 4.5, height: 4.5)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    public func menuWillOpen(_ menu: NSMenu) {
        tracking = true
        // A global capture shortcut can also arrive while this menu is tracking.
        coordinator.dismissStatusMenuForCapture = { [weak menu, weak detailPreview] in
            detailPreview?.hide()
            menu?.cancelTrackingWithoutAnimation()
        }
    }

    public func menuDidClose(_ menu: NSMenu) {
        tracking = false
        detailPreview.hide()
        cancelThumbnails()
        coordinator.dismissStatusMenuForCapture = nil
    }

    public func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard highlightedRow !== item else { return }
        detailPreview.hide()
        let previous = highlightedRow
        highlightedRow = item
        if let label = previous?.representedObject as? StatusMenuLabel {
            previous?.attributedTitle = label.normal
        }
        if let item, let label = item.representedObject as? StatusMenuLabel {
            item.attributedTitle = label.highlighted
            if tracking, let id = label.itemID {
                detailPreview.schedule(for: item, id: id, store: coordinator.store)
            }
        }
    }

    // All hints share one trailing column. Resolve local shortcuts here so AppKit
    // doesn't reserve an additional key-equivalent column beside every preview.
    public func menuHasKeyEquivalent(
        _ menu: NSMenu, for event: NSEvent,
        target: AutoreleasingUnsafeMutablePointer<AnyObject?>, action: UnsafeMutablePointer<Selector?>
    ) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "," where !coordinator.isCapturing: action.pointee = #selector(openSettings)
        case "q": action.pointee = #selector(quitApp)
        default: return false
        }
        target.pointee = self
        return true
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(checkForUpdates) || coordinator.updates.canCheck
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        // Keep the list under the pointer stable until the next opening.
        guard !tracking else { return }
        cancelThumbnails()
        highlightedRow = nil
        menu.removeAllItems()

        let isCapturing = coordinator.isCapturing
        let store = coordinator.store
        let recent = isCapturing ? [] : store.recentItems(limit: coordinator.settings.menuRecentCount)

        @discardableResult
        func add(_ title: String, _ action: Selector, symbol: String, hint: String? = nil) -> NSMenuItem {
            let row = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            row.target = self
            row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            #if compiler(>=6.4)
            if #available(macOS 27.0, *) { row.preferredImageVisibility = .visible }
            #endif
            if let hint, !hint.isEmpty {
                StatusMenuLabel(title: title, detail: hint, compact: recent.isEmpty).apply(to: row)
            }
            return row
        }

        func addHotKeyItem(_ hotKey: HotKeyAction, _ action: Selector, count: Int? = nil) {
            var title = hotKey.title
            if let count {
                let number = count.formatted(.number.locale(L10n.locale))
                title += " (\(number))"
            }
            let hint = coordinator.hotKeyManager.activeBinding(for: hotKey)?.displayLabel
            add(title, action, symbol: hotKey.symbolName, hint: hint)
        }

        if let gif = coordinator.gifSession {
            switch gif.phase {
            case .countdown, .starting:
                add(L10n.GIF.cancel, #selector(handleRecording), symbol: "xmark.circle")
            case .recording:
                add(L10n.GIF.stopRecording, #selector(handleRecording), symbol: "stop.circle",
                    hint: coordinator.hotKeyManager.activeBinding(for: .captureRegion)?.displayLabel)
            case .preview:
                add(L10n.GIF.preview, #selector(handleRecording), symbol: "film")
            case .finishing, .saving:
                let title = gif.phase == .saving ? L10n.GIF.saving : L10n.GIF.finishing
                menu.addItem(withTitle: title, action: nil, keyEquivalent: "").isEnabled = false
            }
        } else if isCapturing {
            menu.addItem(withTitle: L10n.Menu.capturing, action: nil, keyEquivalent: "").isEnabled = false
        } else {
            let historyCount = store.revision < 0 ? nil : store.items.count
            addHotKeyItem(.toggleClipboard, #selector(openClipboard), count: historyCount)
            addHotKeyItem(.captureRegion, #selector(startCapture))

            let access = coordinator.screenAccess
            if access.offersSettings, !access.isChecking {
                access.refresh(granted: PermissionsManager.preflightScreenRecording())
                if access.offersSettings {
                    add(L10n.Menu.openScreenRecording, #selector(openScreenRecordingSettings), symbol: "lock")
                }
            }

            let pinCount = coordinator.pinManager.activePinCount
            if pinCount > 0 {
                add(pinCount == 1 ? L10n.Pin.close : L10n.Menu.closeAllPins, #selector(closeAllPins), symbol: "xmark.rectangle")
            }

            if !recent.isEmpty {
                menu.addItem(.separator())
                menu.addItem(.sectionHeader(title: L10n.Menu.recent))
                let now = Date()
                for item in recent {
                    let preview = item.menuPreview
                    let row = add(preview.summary, #selector(copyRecent(_:)), symbol: preview.symbolName)
                    let age = L10n.menuAge(item.updatedAt, relativeTo: now)
                    StatusMenuLabel(title: preview.summary, detail: age, itemID: item.id).apply(to: row)
                    row.setAccessibilityLabel(L10n.Menu.copyItem(
                        kind: item.kind.displayName, summary: preview.summary, age: age
                    ))
                    if let color = preview.color {
                        row.image = StatusMenuLabel.swatch(color)
                    } else if item.kind == .image {
                        loadThumbnail(for: item, into: row)
                    }
                }
            }
        }

        menu.addItem(.separator())
        if !isCapturing {
            add(L10n.Menu.preferences, #selector(openSettings), symbol: "gearshape", hint: "⌘,")
            if coordinator.updates.isAvailable {
                let version = coordinator.updates.availableVersion
                let title = version.map(L10n.Menu.updateAvailable) ?? L10n.Menu.checkForUpdates
                let symbol = version == nil ? "arrow.triangle.2.circlepath" : "arrow.down.circle.fill"
                add(title, #selector(checkForUpdates), symbol: symbol)
            }
        }
        add(L10n.Menu.quit, #selector(quitApp), symbol: "power", hint: "⌘Q")
    }

    private func loadThumbnail(for item: ClipboardItem, into row: NSMenuItem) {
        guard let fileName = item.imageFileName, let url = coordinator.store.imageURL(for: item) else { return }
        let cache = ClipboardImageCache.shared
        let request = ClipboardImageCache.Request(fileName: fileName, size: .thumbnail)
        if let image = cache.placeholder(for: request) {
            row.image = StatusMenuLabel.thumbnail(image)
            return
        }
        thumbnailTasks.append(Task { [weak row] in
            guard let image = await cache.image(for: request, url: url), !Task.isCancelled else { return }
            row?.image = StatusMenuLabel.thumbnail(image)
        })
    }

    private func cancelThumbnails() {
        for task in thumbnailTasks { task.cancel() }
        thumbnailTasks.removeAll()
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? StatusMenuLabel)?.itemID else { return }
        guard let item = coordinator.store.items.first(where: { $0.id == id }) else {
            coordinator.showHUD(L10n.Menu.itemUnavailable, systemImage: "exclamationmark.circle")
            return
        }
        coordinator.copyClipboardItem(item)
    }

    @objc private func openClipboard() {
        coordinator.toggleClipboardHistory()
    }

    @objc private func startCapture() {
        coordinator.startRegionCapture(afterMenuDismissal: true)
    }

    @objc private func handleRecording() {
        coordinator.gifSession?.captureShortcut()
    }

    @objc private func openScreenRecordingSettings() {
        coordinator.resolveScreenAccess(.openSettings)
    }

    @objc private func closeAllPins() {
        coordinator.pinManager.closeAll()
    }

    @objc private func openSettings() {
        coordinator.openSettings()
    }

    @objc private func checkForUpdates() {
        guard !coordinator.isCapturing else { return }
        coordinator.updates.checkForUpdates()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
