import AppKit
import SnapClipCore
import SwiftUI
import UniformTypeIdentifiers

struct ExcludedClipboardAppsView: View {
    let settings: AppSettings
    let monitor: ClipboardMonitor

    @Environment(\.dismiss) private var dismiss
    @State private var choosingApps = false
    @State private var confirmation: ClipboardExclusionRequest?
    @State private var notices: [String] = []
    @State private var installedNames: [String: String]?

    var body: some View {
        let apps = settings.excludedClipboardApps
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.Exclusions.title, systemImage: "shield.lefthalf.filled")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.Exclusions.summary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .help(L10n.Exclusions.hint)
            ScrollViewReader { proxy in
                appList(apps)
                    .fileImporter(isPresented: $choosingApps, allowedContentTypes: [.applicationBundle],
                                  allowsMultipleSelection: true) { result in
                        switch result {
                        case .success(let urls):
                            if let target = addApps(at: urls) {
                                DispatchQueue.main.async { proxy.scrollTo(target, anchor: .center) }
                            }
                        case .failure(let error):
                            notices = [error.localizedDescription]
                        }
                    }
                    .fileDialogDefaultDirectory(FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first)
                    .fileDialogConfirmationLabel(L10n.Exclusions.add)
            }
            if !notices.isEmpty {
                ScrollView {
                    Text(notices.joined(separator: "\n"))
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(CGFloat(notices.count) * 22, 66))
            }
            HStack {
                Button { choosingApps = true } label: {
                    Label(L10n.Exclusions.addApps, systemImage: "plus")
                }
                Spacer()
                Button(L10n.Exclusions.done) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(22)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand { dismiss() }
        .sheet(item: $confirmation) { request in
            ClipboardExclusionConfirmation(request: request, onCancel: { confirmation = nil }) {
                request.apply(to: monitor)
                confirmation = nil
                notices = []
            }
        }
        .task(id: apps) {
            let names = await Task.detached(priority: .utility) {
                var result: [String: String] = [:]
                for app in apps {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
                        result[app.id] = Self.displayName(at: url)
                    }
                }
                return result
            }.value
            if !Task.isCancelled { installedNames = names }
        }
    }

    private func appList(_ apps: [ClipboardSourceApp]) -> some View {
        let groups = Dictionary(grouping: apps) { installedNames?[$0.id] ?? $0.name }
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(apps) { app in
                    let name = installedNames?[app.id] ?? app.name
                    let missing = installedNames != nil && installedNames?[app.id] == nil
                    HStack(spacing: 10) {
                        if missing {
                            Image(systemName: "app.dashed")
                                .font(.title).foregroundStyle(.secondary)
                                .frame(width: 30, height: 30).accessibilityHidden(true)
                        } else {
                            ClipboardSourceIcon(app: app).frame(width: 30, height: 30)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: name).lineLimit(1)
                            if missing || (groups[name]?.count ?? 0) > 1 {
                                Text(verbatim: (missing ? L10n.Exclusions.missing + " · " : "") + app.bundleID)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .help(name + "\n" + app.bundleID)
                        Spacer()
                        Button(L10n.Exclusions.resume) {
                            let target = ClipboardSourceApp(bundleID: app.bundleID, name: name) ?? app
                            confirmation = ClipboardExclusionRequest(app: target, excluding: false)
                        }
                        .accessibilityLabel(L10n.Exclusions.menu(name, excluding: false))
                    }
                    .frame(height: 49)
                    .id(app.id)
                    if app.id != apps.last?.id { Divider() }
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: CGFloat(min(5, max(apps.count, 2))) * 50)
        .overlay {
            if apps.isEmpty { Text(L10n.Exclusions.empty).foregroundStyle(.secondary) }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.separator, lineWidth: 0.5))
    }

    private nonisolated static func displayName(at url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private func addApps(at urls: [URL]) -> String? {
        var ids = Set(settings.excludedClipboardApps.map(\.id))
        var additions: [ClipboardSourceApp] = []
        var duplicate: ClipboardSourceApp?
        notices = []
        for url in urls {
            let name = Self.displayName(at: url)
            let bundleID = Bundle(url: url)?.bundleIdentifier
            guard let app = ClipboardSourceApp(bundleID: bundleID, name: name) else {
                notices.append(bundleID.map(ClipboardSourceApp.isSnapClip) == true
                               ? L10n.Exclusions.ownApp : L10n.Exclusions.invalid(name))
                continue
            }
            guard ids.insert(app.id).inserted else {
                duplicate = app
                notices.append(L10n.Exclusions.alreadyExcluded(name))
                continue
            }
            additions.append(app)
        }
        if !additions.isEmpty { monitor.excludeClipboardApps(additions) }
        return (additions.first ?? duplicate)?.id
    }
}
