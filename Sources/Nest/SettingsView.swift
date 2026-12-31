import AppKit
import NestCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let coordinator: Coordinator
    let onRequestAccess: () -> Void

    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
    @AppStorage(AppLauncher.hidingKey) private var hideOpenApps = false
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var trusted = DockInspector.isTrusted
    @State private var folderError: String?
    @State private var update = Update.idle
    @State private var confirmingRestore = false
    @State private var restoreError: String?

    init(coordinator: Coordinator, onRequestAccess: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onRequestAccess = onRequestAccess
    }

    var body: some View {
        Form {
            if !trusted {
                Section {
                    LabeledContent {
                        Button("Turn On…", action: onRequestAccess)
                            .buttonStyle(.borderedProminent)
                    } label: {
                        Label(
                            "Drag to merge is off", systemImage: "exclamationmark.triangle.fill")
                        Text(
                            """
                            Nest needs to see where your Dock icons are. In System Settings, \
                            open Privacy & Security > \(DockInspector.permissionName) \
                            and turn on Nest.
                            """)
                    }
                }
            }

            Section {
                Toggle("Show icon in menu bar", isOn: $showMenuBarIcon)
                Toggle("Open Nest at login", isOn: openAtLogin)
                if loginStatus == .requiresApproval {
                    LabeledContent("Allow Nest in Login Items to finish.") {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                ErrorText(loginError)
            } footer: {
                if !showMenuBarIcon {
                    Text("Open Nest again to get back to this window.")
                }
            }

            Section {
                Toggle("Hide open apps from the Dock (experimental)", isOn: $hideOpenApps)
            } footer: {
                Text(
                    """
                    Apps you open from a folder show only in that folder. While hidden, an app \
                    has no menus at the top of the screen and is not in Command-Tab. Apps that \
                    are open already are hidden the next time you open them from a folder.
                    """)
            }

            Section {
                if coordinator.folders.isEmpty {
                    Text("No folders yet.").foregroundStyle(.secondary)
                }
                ForEach(coordinator.folders) { folder in
                    FolderRow(coordinator: coordinator, folder: folder, error: $folderError)
                }
                Button("New Folder…") { folderError = NewFolder.run(coordinator) }
                ErrorText(folderError)
            } header: {
                Text("Folders")
            } footer: {
                if !coordinator.folders.isEmpty {
                    Text(
                        """
                        Click a folder's name to rename it. To make a folder in the Dock, drag \
                        one app onto another and hold until the folder appears.
                        """)
                }
            }

            Section("About") {
                LabeledContent("Version", value: version)
                LabeledContent {
                    Button("Check for Updates", action: checkForUpdates)
                        .disabled(update == .checking)
                } label: {
                    switch update {
                    case .idle: Text("Updates")
                    case .checking: Text("Checking…")
                    case .upToDate: Text("Nest is up to date.")
                    case .available(let tag, _): Text("Version \(tag) is available.")
                    case .failed: Text("Couldn't check for updates.")
                    }
                }
                if case .available(_, let page) = update {
                    Button("Get the New Version") { NSWorkspace.shared.open(page) }
                }
            }

            Section {
                Button("Restore my Dock", role: .destructive) { confirmingRestore = true }
                ErrorText(restoreError)
            } footer: {
                Text("Puts the Dock back the way it was before Nest.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 660)
        .confirmationDialog("Restore your Dock?", isPresented: $confirmingRestore) {
            Button("Restore my Dock", role: .destructive, action: restore)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                """
                Apps you pinned to the Dock since installing Nest will be unpinned, \
                and all Nest folders will be deleted.
                """)
        }
        // Permissions and login items are changed in System Settings, so look again on return.
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in refresh() }
        .onAppear(perform: refresh)
        .task {
            // macOS doesn't announce when the permission is granted.
            while !Task.isCancelled {
                trusted = DockInspector.isTrusted
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var openAtLogin: Binding<Bool> {
        Binding {
            loginStatus == .enabled || loginStatus == .requiresApproval
        } set: { on in
            loginError = nil
            do {
                if on {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                loginError = "Couldn't change this. \(error.localizedDescription)"
            }
            loginStatus = SMAppService.mainApp.status
        }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private func refresh() {
        trusted = DockInspector.isTrusted
        loginStatus = SMAppService.mainApp.status
    }

    private func checkForUpdates() {
        update = .checking
        Task {
            do {
                let latest = try await UpdateCheck.latest()
                update =
                    UpdateCheck.isNewer(latest.tag, than: version)
                    ? .available(latest.tag, latest.page) : .upToDate
            } catch UpdateCheck.Failure.noRelease {
                update = .upToDate
            } catch {
                update = .failed
            }
        }
    }

    private func restore() {
        do {
            try coordinator.restoreDock()
            restoreError = nil
        } catch {
            restoreError = failureMessage("Couldn't restore your Dock.", error)
        }
    }

    private enum Update: Equatable {
        case idle, checking, upToDate, failed
        case available(String, URL)
    }
}

/// A folder's name, editable in place, and how many apps it holds.
private struct FolderRow: View {
    let coordinator: Coordinator
    let folder: Folder
    @Binding var error: String?

    @State private var name = ""
    @State private var confirmingDelete = false
    @FocusState private var editing: Bool

    var body: some View {
        LabeledContent {
            HStack(spacing: 12) {
                Text(folder.apps.count == 1 ? "1 app" : "\(folder.apps.count) apps")
                if !coordinator.isInDock(folder) {
                    Button("Add to Dock") {
                        attempt("Couldn't add the folder.") {
                            try coordinator.addToDock(folder.id)
                        }
                    }
                }
                Button("Delete Folder", systemImage: "trash") { confirmingDelete = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Delete Folder")
            }
        } label: {
            TextField("Folder name", text: $name)
                .labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(.leading)
                .focused($editing)
                .onSubmit(rename)
        }
        .confirmationDialog("Delete “\(folder.name)”?", isPresented: $confirmingDelete) {
            Button("Delete Folder", role: .destructive) {
                attempt("Couldn't delete the folder.") { try coordinator.delete(folder.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its apps stay on your Mac, but they won't go back to the Dock.")
        }
        .onAppear { name = folder.name }
        .onChange(of: folder.name) { name = folder.name }
        .onChange(of: editing) { if !editing { rename() } }
    }

    private func rename() {
        guard name != folder.name else { return }
        attempt("Couldn't rename the folder.") { try coordinator.rename(folder.id, to: name) }
        // The saved name can differ from what was typed.
        name = coordinator.folder(folder.id)?.name ?? folder.name
    }

    private func attempt(_ failure: String, _ change: () throws -> Void) {
        do {
            try change()
            error = nil
        } catch {
            self.error = failureMessage(failure, error)
        }
    }
}

private struct ErrorText: View {
    let message: String?

    init(_ message: String?) { self.message = message }

    var body: some View {
        if let message {
            Text(message).foregroundStyle(.red)
        }
    }
}
