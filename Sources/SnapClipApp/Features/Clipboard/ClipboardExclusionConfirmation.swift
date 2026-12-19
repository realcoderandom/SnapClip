import AppKit
import SnapClipCore
import SwiftUI

/// Capture both the target and the requested operation when the menu is built.
/// A second change to the list must never turn an exclusion into a removal.
struct ClipboardExclusionRequest: Identifiable {
    let app: ClipboardSourceApp
    let excluding: Bool
    var id: String { app.id }

    @MainActor
    func apply(to monitor: ClipboardMonitor) {
        if excluding {
            monitor.excludeClipboardApps([app])
        } else {
            monitor.resumeClipboardRecording(for: app)
        }
    }
}

struct ClipboardSourceIcon: View {
    let app: ClipboardSourceApp
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
            }
        }
        .scaledToFit()
        .accessibilityHidden(true)
        .task(id: app.id) {
            icon = await AppIconProvider.shared.loadIcon(forBundleID: app.bundleID)
        }
    }
}

struct ClipboardExclusionConfirmation: View {
    let request: ClipboardExclusionRequest
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        let name = request.app.name
        VStack(spacing: 10) {
            ClipboardSourceIcon(app: request.app)
                .frame(width: 40, height: 40)
            Text(L10n.Exclusions.question(name, excluding: request.excluding))
                .font(.headline)
                .lineLimit(3)
                .truncationMode(.middle)
                .help(name + "\n" + request.app.bundleID)
                .accessibilityAddTraits(.isHeader)
            Text(request.excluding ? L10n.Exclusions.excludeMessage(name) : L10n.Exclusions.resumeMessage)
                .lineLimit(6)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(L10n.Common.cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(request.excluding ? L10n.Exclusions.confirmExclude : L10n.Exclusions.confirmResume,
                       action: onConfirm)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .padding(22)
        .frame(width: 338)
        .fixedSize(horizontal: false, vertical: true)
    }
}
