import NestCore
import SwiftUI

@main
struct NestApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    // Nest draws its own windows; this scene only provides the standard menus, so that copy and
    // paste work in text fields.
    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…", action: delegate.showSettings).keyboardShortcut(",")
                }
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var coordinator: Coordinator?
    private(set) var popup: PopupController?
    private var watcher: DragWatcher?
    private var menuBarItem: MenuBarItem?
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
        menuBarItem = MenuBarItem(
            coordinator: coordinator,
            onOpenFolder: { [weak self] in self?.popup?.show($0, naming: false, menuBarItem: $1) },
            onSettings: { [weak self] in self?.showSettings() })
        let watcher = DragWatcher { [weak self] in self?.dropped($0, on: $1) }
        self.watcher = watcher
        Task {
            // macOS doesn't announce when the permission is granted.
            while !DockInspector.isTrusted { try? await Task.sleep(for: .seconds(1)) }
            watcher.start()
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(drainInbox), name: .init(NestPaths.inboxNotification),
            object: nil)
        drainInbox()
        if coordinator.folders.isEmpty || !DockInspector.isTrusted { showSettings() }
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
