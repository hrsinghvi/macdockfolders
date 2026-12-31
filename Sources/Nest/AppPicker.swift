import NestCore
import SwiftUI

/// A searchable list of the installed apps, to add several at once.
struct AppPicker: View {
    let folder: Folder
    let onAdd: ([URL]) -> Void

    /// Nil while looking.
    @State private var apps: [URL]?
    @State private var chosen: [URL] = []
    @State private var search = ""
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Add Apps to “\(folder.name)”").font(.headline).lineLimit(1)
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($searching)
            }
            .padding()
            Divider()
            list.frame(maxHeight: .infinity)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(chosen.count > 1 ? "Add \(chosen.count) Apps" : "Add App") {
                    onAdd(chosen)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty)
            }
            .padding()
        }
        .frame(width: 400, height: 520)
        .onAppear { searching = true }
        .task { apps = await Task.detached { InstalledApps.all() }.value }
    }

    @ViewBuilder private var list: some View {
        if let found {
            if found.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView("No Apps Found", systemImage: "app.dashed")
                } else {
                    ContentUnavailableView.search(text: search)
                }
            } else {
                List(found, id: \.self, rowContent: row).listStyle(.inset)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private var found: [URL]? {
        guard !search.isEmpty else { return apps }
        return apps?.filter { name($0).localizedStandardContains(search) }
    }

    private func row(_ app: URL) -> some View {
        let inside = folder.apps.contains { $0.path == app.standardizedFileURL.path }
        let isOn = Binding {
            inside || chosen.contains(app)
        } set: { on in
            if on { chosen.append(app) } else { chosen.removeAll { $0 == app } }
        }
        return Toggle(isOn: isOn) {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                    .resizable()
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                Text(name(app)).lineLimit(1)
                Spacer()
                if inside { Text("In folder").font(.callout).foregroundStyle(.secondary) }
            }
            .contentShape(.rect)
        }
        .toggleStyle(.checkbox)
        .disabled(inside)
    }

    private func name(_ app: URL) -> String { app.deletingPathExtension().lastPathComponent }
}
