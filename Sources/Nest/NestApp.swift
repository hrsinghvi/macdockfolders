import NestCore
import SwiftUI

@main
struct NestApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true

    var body: some Scene {
        MenuBarExtra("Nest", systemImage: "square.grid.2x2", isInserted: $showMenuBarIcon) {
            if let coordinator = delegate.coordinator {
                MenuBarContent(
                    coordinator: coordinator,
                    onOpenFolder: { delegate.popup?.show($0, naming: false) },
                    onSettings: delegate.showSettings)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var coordinator: Coordinator?
    private(set) var popup: PopupController?
    private var watcher: DragWatcher?
    private var settings: NSWindow?

    override init() {
        super.init()
        do {
            let coordinator = try Coordinator()
            self.coordinator = coordinator
            popup = PopupController(coordinator: coordinator)
        } catch {
            // Reported in applicationDidFinishLaunching, once alerts can be shown.
        }
    }

    func applicationDidFinishLaunching(_: Notification) {
        guard let coordinator else {
            let alert = NSAlert()
            alert.messageText = "Nest can't read your folders"
            alert.informativeText =
                "The file folders.json in \(NestPaths.support.path) is damaged. "
                + "Nest left it untouched. Move it away to start fresh."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        let watcher = DragWatcher { [weak self] in self?.dropped($0, on: $1) }
        watcher.start()
        self.watcher = watcher
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(drainInbox), name: .init(NestPaths.inboxNotification),
            object: nil)
        drainInbox()
        if coordinator.folders.isEmpty { showSettings() }
    }

    func applicationDidBecomeActive(_: Notification) {
        // Picks up Accessibility permission granted while Nest was running.
        watcher?.start()
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        showSettings()
        return false
    }

    func application(_: NSApplication, open urls: [URL]) {
        for id in urls.compactMap(NestURL.folderID) where coordinator?.folder(id) != nil {
            popup?.show(id, naming: false)
        }
    }

    func showSettings() {
        guard let coordinator else { return }
        if settings == nil {
            let view = SettingsView(
                coordinator: coordinator, onRequestAccess: DragWatcher.requestPermission)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Nest"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    @objc private func drainInbox() {
        attempt { try coordinator?.drainInbox() }
    }

    private func dropped(_ dragged: URL, on target: URL) {
        guard let coordinator, coordinator.folder(at: dragged) == nil else { return }
        attempt {
            if let folder = coordinator.folder(at: target) {
                try coordinator.add([dragged], to: folder.id)
            } else {
                let folder = try coordinator.makeFolder(target: target, dragged: dragged)
                Task { await showWhenInDock(folder) }
            }
        }
    }

    /// The Dock takes a moment to come back after a change.
    private func showWhenInDock(_ folder: Folder) async {
        guard let url = coordinator?.appURL(folder).standardizedFileURL.path else { return }
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(100))
            if DockInspector.items().contains(where: { $0.url.path == url }) { break }
        }
        popup?.show(folder.id, naming: true)
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { NSApp.presentError(error) }
    }
}
