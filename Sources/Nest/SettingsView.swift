import AppKit
import NestCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let coordinator: Coordinator
    let onRequestAccess: () -> Void

    @AppStorage(AppDelegate.dockIconKey) private var showDockIcon = true
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
    @AppStorage(AppSwitcher.key) private var switcher = AppSwitcher.Shortcut.option
    @AppStorage(AppLauncher.hidingKey) private var hideOpenApps = false
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var trusted = DockInspector.isTrusted
    @State private var update = Update.idle
    @State private var confirmingRestore = false
    @State private var restoreError: String?

    var body: some View {
        Form {
            Section("Permission") {
                if trusted {
                    LabeledContent("Drag to merge") {
                        Label("On", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                } else {
                    LabeledContent {
                        Button("Turn On…", action: onRequestAccess)
                            .buttonStyle(.borderedProminent)
                    } label: {
                        Label("Drag to merge is off", systemImage: "exclamationmark.triangle.fill")
                        Text(DockInspector.permissionHelp)
                    }
                }
            }

            Section {
                Toggle("Show Nest in Dock", isOn: $showDockIcon)
                Toggle("Show Nest in menu bar", isOn: $showMenuBarIcon)
                Toggle("Open Nest at login", isOn: openAtLogin)
                if loginStatus == .requiresApproval {
                    LabeledContent("Allow Nest in Login Items to finish.") {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                ErrorText(loginError)
            } footer: {
                if !showMenuBarIcon && !showDockIcon {
                    Text("Nest keeps running. To get back to it, open it from Applications.")
                }
            }

            Section {
                Toggle("Hide open apps (experimental)", isOn: $hideOpenApps)
            } footer: {
                Text(
                    """
                    Apps you open from a folder show only in that folder. While hidden, an app \
                    has no menus at the top of the screen and is not in Command-Tab. Applies to \
                    folders where you haven't chosen this yourself. Turn it off to give open apps their \
                    menus back.
                    """)
            }

            Section {
                Picker("Switch apps with", selection: $switcher) {
                    Text("Command-Tab").tag(AppSwitcher.Shortcut.command)
                    Text("Option-Tab").tag(AppSwitcher.Shortcut.option)
                    Text("Off").tag(AppSwitcher.Shortcut.off)
                }
            } footer: {
                Text(
                    """
                    Nest's switcher also has the apps that are hidden. Command-Tab replaces the \
                    one of macOS while Nest is open.
                    """)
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
        .frame(width: 460, height: 640)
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
        // Login items are changed in System Settings, so look again on return.
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in loginStatus = SMAppService.mainApp.status }
        .onPermissionChange($trusted)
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

private struct ErrorText: View {
    let message: String?

    init(_ message: String?) { self.message = message }

    var body: some View {
        if let message {
            Text(message).foregroundStyle(.red)
        }
    }
}
