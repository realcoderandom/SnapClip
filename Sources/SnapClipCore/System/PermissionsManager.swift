import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation
import Observation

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

/// Shared by capture shortcuts and the permissions pane for the life of the app.
/// A false preflight cannot tell us if macOS has presented or dismissed a prompt.
@MainActor
@Observable
public final class ScreenRecordingAccess {
    public enum Intent: Sendable { case capture, authorize, openSettings }
    public enum Action: Equatable, Sendable { case none, capture, showHint, openSettings }

    private enum State: Equatable { case unknown, granted, needsSettings, captureDeclined }
    private var state: State = .unknown
    public private(set) var isChecking = false
    public var isGranted: Bool { state == .granted }
    public var offersSettings: Bool { state == .needsSettings || state == .captureDeclined }

    private let preflight: @MainActor () async -> Bool
    private let request: @MainActor () async -> Bool
    private var nextHint = ContinuousClock.Instant.now

    public convenience init() {
        self.init(
            preflight: { await Task.detached { PermissionsManager.preflightScreenRecording() }.value },
            request: { await Task.detached { PermissionsManager.requestScreenRecording() }.value }
        )
    }

    init(preflight: @escaping @MainActor () async -> Bool, request: @escaping @MainActor () async -> Bool) {
        self.preflight = preflight
        self.request = request
    }

    public func refresh(granted: Bool) {
        // A real capture can fail even when preflight reports access. In that case,
        // keep the settings link until capture succeeds or we observe a new grant.
        if granted {
            if state != .captureDeclined { state = .granted }
        } else if state != .unknown {
            state = .needsSettings
        }
    }

    public func recordCapture(granted: Bool) {
        state = granted ? .granted : .captureDeclined
    }

    public func resolve(_ intent: Intent) async -> Action {
        guard !isChecking, !Task.isCancelled else { return .none }
        if intent == .openSettings { return offersSettings ? .openSettings : .none }
        isChecking = true
        defer { isChecking = false }

        let allowed = await preflight()
        guard !Task.isCancelled else { return .none }
        refresh(granted: allowed)
        if allowed { return intent == .capture ? .capture : .none }
        if offersSettings {
            guard intent == .capture, .now >= nextHint else { return .none }
            nextHint = .now + .seconds(2)
            return .showHint
        }

        // Mark the attempt before calling macOS, including when it returns immediately.
        state = .needsSettings
        var granted = await request()
        if !granted, !Task.isCancelled { granted = await preflight() }
        guard !Task.isCancelled else { return .none }
        refresh(granted: granted)
        return granted && intent == .capture ? .capture : .none
    }
}

@MainActor
public enum PermissionsManager {
    public static func currentStatus() -> PermissionStatus {
        PermissionStatus(
            screenRecording: preflightScreenRecording(),
            accessibility: AXIsProcessTrusted()
        )
    }

    public nonisolated static func preflightScreenRecording() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public nonisolated static func requestScreenRecording() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public static func requestAccessibilityPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    public static func openScreenRecordingSettings() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        else { return false }
        return NSWorkspace.shared.open(url)
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
