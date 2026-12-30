import AppKit
import NestCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let coordinator: Coordinator
    let onRequestAccess: () -> Void

    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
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
                    Text("Click a folder's name to rename it.")
                }
            }

            Section("Accessibility") {
                LabeledContent {
                    if !trusted {
                        Button("Allow Access…", action: onRequestAccess)
                    }
                } label: {
                    Text(trusted ? "Access allowed" : "Access not allowed")
                    Text("Nest uses this to see when you drop one app on another.")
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
    @FocusState private var editing: Bool

    var body: some View {
        LabeledContent {
            Text(folder.apps.count == 1 ? "1 app" : "\(folder.apps.count) apps")
        } label: {
            TextField("Folder name", text: $name)
                .labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(.leading)
                .focused($editing)
                .onSubmit(rename)
        }
        .onAppear { name = folder.name }
        .onChange(of: folder.name) { name = folder.name }
        .onChange(of: editing) { if !editing { rename() } }
    }

    private func rename() {
        guard name != folder.name else { return }
        do {
            try coordinator.rename(folder.id, to: name)
            error = nil
        } catch {
            self.error = failureMessage("Couldn't rename the folder.", error)
        }
        // The saved name can differ from what was typed.
        name = coordinator.folder(folder.id)?.name ?? folder.name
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
