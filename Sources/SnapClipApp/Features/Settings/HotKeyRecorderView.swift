import AppKit
import SnapClipCore
import SwiftUI

struct HotKeyRecorderControl: View {
    let action: HotKeyAction
    let binding: HotKeyBinding?
    let isRecording: Bool
    let isCustom: Bool
    let hasError: Bool
    let modifiers: NSEvent.ModifierFlags
    let onToggleRecording: () -> Void
    let onClear: () -> Void
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggleRecording) {
                HStack(spacing: 4) {
                    if isRecording {
                        let held = HotKeyBinding.modifierTokens(forCocoaModifiers: modifiers)
                        ForEach(held, id: \.self) { keyCap($0) }
                        Text(held.isEmpty ? L10n.Settings.pressShortcut : "…")
                            .font(.callout)
                            .foregroundStyle(Color.accentColor)
                    } else if let binding {
                        ForEach(Array(binding.keycapTokens.enumerated()), id: \.offset) { _, token in
                            keyCap(token)
                        }
                    } else {
                        Text(L10n.Settings.notSet).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(minWidth: 106, minHeight: 29)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(outline, lineWidth: isRecording ? 1.5 : 0.75))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.Settings.shortcutLabel(action.title))
            .accessibilityValue(isRecording ? L10n.Settings.pressShortcut : binding?.displayLabel ?? L10n.Settings.notSet)

            if isRecording {
                Button(action: onToggleRecording) {
                    Image(systemName: "xmark").frame(width: 24, height: 26)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.Settings.cancelRecording)
                .help(L10n.Settings.cancelRecordingHelp)
            } else {
                Menu {
                    Button(L10n.Settings.clearShortcut, action: onClear).disabled(binding == nil)
                    Button(L10n.Settings.resetShortcut(action.defaultBinding.displayLabel), action: onReset)
                        .disabled(!isCustom)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 26)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L10n.Settings.shortcutOptions(action.title))
            }
        }
    }

    private var outline: Color {
        if hasError { return .red }
        return isRecording ? .accentColor : .primary.opacity(0.15)
    }

    private func keyCap(_ token: String) -> some View {
        Text(token)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .monospacedDigit()
            .padding(.horizontal, 4)
            .frame(minWidth: 19, minHeight: 19)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 0.5, y: 1)
    }
}
