import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation

public struct PermissionStatus: Equatable, Sendable {
    public let screenRecording: Bool
    public let accessibility: Bool

    public init(screenRecording: Bool, accessibility: Bool) {
        self.screenRecording = screenRecording
        self.accessibility = accessibility
    }

    public func clipboardAction(
        _ preference: ClipboardReturnAction, alternate: Bool = false, hasTarget: Bool = true
    ) -> ClipboardReturnAction {
        guard accessibility, hasTarget else { return .copy }
        return alternate ? preference.alternate : preference
    }
}

@MainActor
public enum PermissionsManager {
    public static func currentStatus() -> PermissionStatus {
        PermissionStatus(
            screenRecording: CGPreflightScreenCaptureAccess(),
            accessibility: AXIsProcessTrusted()
        )
    }

    public static func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
    }

    public static func requestAccessibilityPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
