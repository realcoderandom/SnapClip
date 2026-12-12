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
                        Text(held.isEmpty ? "按下快捷键" : "…")
                            .font(.callout)
                            .foregroundStyle(Color.accentColor)
                    } else if let binding {
                        ForEach(Array(binding.keycapTokens.enumerated()), id: \.offset) { _, token in
                            keyCap(token)
                        }
                    } else {
                        Text("未设置").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(minWidth: 106, minHeight: 29)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(outline, lineWidth: isRecording ? 1.5 : 0.75))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(action.title)快捷键")
            .accessibilityValue(isRecording ? "按下快捷键" : binding?.displayLabel ?? "未设置")

            if isRecording {
                Button(action: onToggleRecording) {
                    Image(systemName: "xmark").frame(width: 24, height: 26)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("取消录制")
                .help("取消录制 (Esc)")
            } else {
                Menu {
                    Button("清除快捷键", action: onClear).disabled(binding == nil)
                    Button("恢复为 \(action.defaultBinding.displayLabel)", action: onReset).disabled(!isCustom)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 26)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("\(action.title)的选项")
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
