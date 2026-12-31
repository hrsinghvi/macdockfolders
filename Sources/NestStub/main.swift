import AppKit
import NestCore

/// Runs inside every folder app. Tells Nest that the folder was clicked or got apps dropped on it,
/// then quits.
@MainActor
final class Stub: NSObject, NSApplicationDelegate {
    private var handled = false

    // At launch, dropped files arrive before applicationDidFinishLaunching.
    func application(_ application: NSApplication, open urls: [URL]) {
        handle(urls.compactMap(AppRef.init).map(\.path))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        handle([])
    }

    private func handle(_ apps: [String]) {
        guard !handled else { return }
        handled = true
        Task {
            do {
                try await apps.isEmpty ? openFolder() : add(apps)
            } catch {
                alert(error.localizedDescription)
            }
            NSApp.terminate(nil)
        }
    }

    private var folderID: UUID? {
        (Bundle.main.object(forInfoDictionaryKey: "NestFolderID") as? String).flatMap(UUID.init)
    }

    private var nest: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: NestPaths.bundleID)
    }

    private func openFolder() async throws {
        guard let folderID, let nest else { return alertMissing() }
        let link = URL(string: "nest://open?folder=\(folderID.uuidString)")!
        // Only the popup should show. Activating Nest would bring its window to the front as well.
        let quietly = NSWorkspace.OpenConfiguration()
        quietly.activates = false
        try await NSWorkspace.shared.open(
            [link], withApplicationAt: nest, configuration: quietly)
    }

    private func add(_ apps: [String]) async throws {
        guard let folderID, let nest else { return alertMissing() }
        try FileManager.default.createDirectory(
            at: NestPaths.inbox, withIntermediateDirectories: true)
        try JSONEncoder().encode(AddRequest(folder: folderID, paths: apps))
            .write(to: NestPaths.inbox.appending(path: "\(UUID()).json"), options: .atomic)
        if NSRunningApplication.runningApplications(withBundleIdentifier: NestPaths.bundleID)
            .isEmpty
        {
            let quietly = NSWorkspace.OpenConfiguration()
            quietly.activates = false
            try await NSWorkspace.shared.openApplication(at: nest, configuration: quietly)
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(NestPaths.inboxNotification), object: nil, userInfo: nil,
            deliverImmediately: true)
    }

    private func alertMissing() {
        alert("Nest is not installed. Install Nest to use this folder, or remove it from the Dock.")
    }

    private func alert(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "This folder can’t open"
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }
}

let stub = Stub()
NSApplication.shared.delegate = stub
NSApp.setActivationPolicy(.accessory)
NSApp.run()
