import NestCore
import SwiftUI

/// Ready-made folders for the apps in the Dock. Changes nothing until one is accepted.
struct SuggestionsView: View {
    let coordinator: Coordinator
    /// Called with a folder that was just made.
    let onCreate: (UUID) -> Void
    var prefs: any DockPreferences = SystemDockPreferences()

    @State private var groups: [Suggestions.Group] = []
    @State private var errors: [String: String] = [:]

    var body: some View {
        Group {
            if groups.isEmpty {
                ContentUnavailableView(
                    "No Suggestions", systemImage: "sparkles",
                    description: Text(
                        "Nest suggests a folder when two or more apps of a kind are in the Dock "
                            + "and in no folder yet."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Apps in your Dock that belong together. Sorted on this Mac.")
                            .foregroundStyle(.secondary)
                        ForEach(groups) { card($0) }
                    }
                    .padding(20)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        // Again after folders change: their apps are no longer on offer.
        .task(id: coordinator.folders) { load() }
    }

    private func card(_ group: Suggestions.Group) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(nsImage: FolderIcon.render(apps: group.apps, style: FolderStyle(), size: 128))
                    .resizable()
                    .frame(width: 64, height: 64)
                    // The glass tile alone is all but invisible on a light card.
                    .background {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(.tertiary)
                            .padding(6.25)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.name).font(.headline)
                    Text(group.apps.map(Self.name).formatted(.list(type: .and)))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button("Create Folder") { create(group) }
                    .accessibilityLabel("Create \(group.name) folder")
            }
            if let error = errors[group.id] {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }

    private func create(_ group: Suggestions.Group) {
        do {
            let folder = try coordinator.makeFolder(name: group.name, apps: group.apps)
            errors[group.id] = nil
            load()
            onCreate(folder.id)
        } catch {
            errors[group.id] = error.localizedDescription
        }
    }

    private func load() {
        groups = Suggestions.groups(
            for: Self.candidates(prefs: prefs, coordinator: coordinator)
                .map { ($0, Suggestions.category(of: $0)) })
    }

    private static func name(_ app: URL) -> String {
        app.deletingPathExtension().lastPathComponent
    }

    /// Apps pinned in the Dock that no folder has.
    static func candidates(prefs: any DockPreferences, coordinator: Coordinator) -> [URL] {
        let inFolders = coordinator.folders.flatMap(\.apps)
        return (prefs.read() ?? []).compactMap(DockEditor.url(of:)).filter { url in
            guard let app = AppRef(url: url), coordinator.folder(at: url) == nil else {
                return false
            }
            return app.bundleID != NestPaths.bundleID
                && !inFolders.contains {
                    $0.path == app.path || (app.bundleID != nil && $0.bundleID == app.bundleID)
                }
        }
    }
}
