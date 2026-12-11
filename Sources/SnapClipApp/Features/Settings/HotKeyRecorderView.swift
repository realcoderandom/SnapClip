import AppKit
import Carbon
import SnapClipCore
import SwiftUI

struct HotKeyRecorderControl: View {
    let binding: HotKeyBinding?
    let isRecording: Bool
    let isCustom: Bool
    let isRegistrationFailed: Bool
    let onToggleRecording: () -> Void
    let onRecord: (HotKeyBinding) -> Void
    let onClear: () -> Void
    let onReset: () -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    @State private var isAreaHovered = false
    @State private var liveModifiers: NSEvent.ModifierFlags = []
    @State private var monitorController = HotKeyCaptureMonitor()

    var body: some View {
        HStack(spacing: 6) {
            if isRegistrationFailed && !isRecording {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text("冲突")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.5))
            }

            if isCustom && !isRecording {
                RecorderMiniIconButton(
                    systemImage: "arrow.uturn.backward",
                    helpText: "恢复默认",
                    muted: !isAreaHovered,
                    action: onReset
                )
            }

            if isRecording {
                RecorderMiniIconButton(
                    systemImage: "xmark",
                    helpText: "取消",
                    action: onCancel
                )
            } else if binding != nil {
                RecorderMiniIconButton(
                    systemImage: "xmark.circle.fill",
                    helpText: "清除",
                    muted: !isAreaHovered,
                    action: onClear
                )
            }

            Button(action: onToggleRecording) {
                HStack(spacing: 3.5) {
                    if isRecording {
                        let heldTokens = HotKeyBinding.modifierTokens(forCocoaModifiers: liveModifiers)
                        if heldTokens.isEmpty {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 5.5, height: 5.5)
                            Text("按下快捷键")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        } else {
                            ForEach(heldTokens, id: \.self) { token in
                                HotKeyCap(label: token, active: true)
                            }
                            Text("…")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    } else if let binding {
                        ForEach(Array(binding.keycapTokens.enumerated()), id: \.offset) { _, token in
                            HotKeyCap(label: token, active: false)
                        }
                    } else {
                        Text("未设置")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(minWidth: 102, minHeight: 26, maxHeight: 26)
                .background(backgroundFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: isRecording ? 1.25 : 0.75)
                )
                .shadow(
                    color: isRecording ? Color.accentColor.opacity(0.22) : .clear,
                    radius: isRecording ? 4 : 0
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
            .accessibilityLabel(binding?.displayLabel ?? "未设置")
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isAreaHovered = hovering
            }
        }
        .onChange(of: isRecording, initial: true) { _, recording in
            if recording {
                liveModifiers = NSEvent.modifierFlags.intersection([.control, .option, .shift, .command])
                monitorController.start(
                    onFlagsChanged: { flags in
                        liveModifiers = flags.intersection([.control, .option, .shift, .command])
                    },
                    onKeyDown: { event in
                        handleCapturedKeyDown(event)
                    }
                )
            } else {
                liveModifiers = []
                monitorController.stop()
            }
        }
        .onDisappear {
            monitorController.stop()
        }
    }

    private var backgroundFill: Color {
        if isRecording {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.09)
        }
        if isHovered {
            return colorScheme == .dark
                ? Color.white.opacity(0.085)
                : Color.black.opacity(0.045)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.045)
            : Color.black.opacity(0.028)
    }

    private var borderColor: Color {
        if isRecording {
            return Color.accentColor.opacity(0.85)
        }
        if isRegistrationFailed {
            return Color.orange.opacity(0.75)
        }
        if isHovered {
            return colorScheme == .dark
                ? Color.white.opacity(0.22)
                : Color.black.opacity(0.18)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.11)
            : Color.black.opacity(0.10)
    }

    private func handleCapturedKeyDown(_ event: NSEvent) -> Bool {
        let keyCode = UInt32(event.keyCode)
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])

        if Int(keyCode) == kVK_Escape {
            onCancel()
            return true
        }

        if flags.isEmpty && (Int(keyCode) == kVK_Delete || Int(keyCode) == kVK_ForwardDelete) {
            onClear()
            return true
        }

        if HotKeyBinding.isModifierKeyCode(keyCode) {
            return true
        }

        guard let newBinding = HotKeyBinding.make(keyCode: keyCode, cocoaModifiers: flags) else {
            NSSound.beep()
            return true
        }

        onRecord(newBinding)
        return true
    }
}

private struct HotKeyCap: View {
    let label: String
    let active: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(label)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(active ? Color.accentColor : Color.primary.opacity(0.88))
            .padding(.horizontal, label.count > 1 ? 5.5 : 4)
            .frame(minWidth: 19, minHeight: 18, maxHeight: 18)
            .background(capBackground, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(capBorder, lineWidth: 0.5)
            )
            .shadow(
                color: colorScheme == .dark
                    ? Color.black.opacity(0.35)
                    : Color.black.opacity(0.08),
                radius: 0.5,
                x: 0,
                y: 1
            )
    }

    private var capBackground: LinearGradient {
        if active {
            return LinearGradient(
                colors: [Color.accentColor.opacity(0.20), Color.accentColor.opacity(0.12)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        if colorScheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.14), Color.white.opacity(0.08)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Color.white, Color(white: 0.96)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var capBorder: Color {
        if active {
            return Color.accentColor.opacity(0.38)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.16)
            : Color.black.opacity(0.12)
    }
}

private struct RecorderMiniIconButton: View {
    let systemImage: String
    let helpText: String
    var muted: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .opacity(muted && !isHovered ? 0.35 : 0.9)
                .frame(width: 22, height: 22)
                .background(
                    isHovered ? Color.primary.opacity(0.08) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .help(helpText)
        .accessibilityLabel(helpText)
    }
}

@MainActor
private final class HotKeyCaptureMonitor {
    private nonisolated(unsafe) var monitor: Any?

    func start(
        onFlagsChanged: @escaping @MainActor (NSEvent.ModifierFlags) -> Void,
        onKeyDown: @escaping @MainActor (NSEvent) -> Bool
    ) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let handled = MainActor.assumeIsolated {
                switch event.type {
                case .flagsChanged:
                    onFlagsChanged(event.modifierFlags)
                    return false
                case .keyDown:
                    return onKeyDown(event)
                default:
                    return false
                }
            }
            return handled ? nil : event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}
