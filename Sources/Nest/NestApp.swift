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
    static let dockIconKey = "showDockIcon"

    private(set) var popup: PopupController?
    private var session: DockSession?
    private var watcher: DragWatcher?
    private var dots: DockDots?
    private var menuBarItem: MenuBarItem?
    private var window: NestWindow?
    private var hotKeys: HotKeys?
    private var switcher: AppSwitcher?
    private var settings: NSWindow?

    override init() {
        super.init()
        do {
            let coordinator = try Coordinator()
            self.coordinator = coordinator
            let session = DockSession(coordinator: coordinator) { [weak self] in
                self?.popup?.show($0, naming: false)
            }
            self.session = session
            popup = PopupController(coordinator: coordinator, session: session)
            window = NestWindow(
                model: WindowModel(coordinator: coordinator, session: session),
                onRequestAccess: DragWatcher.requestPermission)
        } catch {
            // Reported in applicationDidFinishLaunching, once alerts can be shown.
        }
    }

    /// Info.plist has Nest start without a Dock icon, so none flashes up when it is turned off.
    func applicationWillFinishLaunching(_: Notification) {
        UserDefaults.standard.register(defaults: [
            Self.dockIconKey: true, AppSwitcher.key: AppSwitcher.Shortcut.option.rawValue,
        ])
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateSwitcher), name: UserDefaults.didChangeNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateDockIcon), name: UserDefaults.didChangeNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateHiddenApps), name: UserDefaults.didChangeNotification,
            object: nil)
        updateDockIcon()
    }

    @objc private func updateHiddenApps() {
        if let coordinator { AppLauncher.update(coordinator.folders) }
    }

    @objc private func updateSwitcher() {
        let shortcut = UserDefaults.standard.string(forKey: AppSwitcher.key) ?? ""
        switcher?.shortcut = .init(rawValue: shortcut) ?? .off
    }

    @objc private func updateDockIcon() {
        let policy: NSApplication.ActivationPolicy =
            UserDefaults.standard.bool(forKey: Self.dockIconKey) ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        let window = NSApp.keyWindow
        NSApp.setActivationPolicy(policy)
        // macOS puts an app that loses its Dock icon behind the others.
        guard let window else { return }
        DispatchQueue.main.async {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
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
        coordinator.updateFolderApps()
        session?.resume()
        menuBarItem = MenuBarItem(
            coordinator: coordinator,
            onOpenFolder: { [weak self] in self?.popup?.show($0, naming: false, menuBarItem: $1) },
            onOpenNest: { [weak self] in self?.window?.show() },
            onNewFolder: { [weak self] in
                self?.window?.show()
                self?.window?.model.newFolder()
            },
            onSettings: { [weak self] in self?.showSettings() })
        let watcher = DragWatcher(
            preview: { [weak self] in self?.preview($0, $1) ?? NSImage() },
            onDrop: { [weak self] in self?.dropped($0, on: $1, preview: $2) })
        self.watcher = watcher
        let dots = session.map { DockDots(coordinator: coordinator, session: $0) }
        self.dots = dots
        Task {
            // macOS doesn't announce when the permission is granted.
            while !DockInspector.isTrusted { try? await Task.sleep(for: .seconds(1)) }
            watcher.start()
            dots?.start()
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(drainInbox), name: .init(NestPaths.inboxNotification),
            object: nil)
        drainInbox()
        let hotKeys = HotKeys { [weak self] in self?.popup?.show($0, naming: false) }
        self.hotKeys = hotKeys
        Task {
            for await folders in Observations({ coordinator.folders }) {
                hotKeys.update(folders)
                AppLauncher.update(folders)
            }
        }
        switcher = AppSwitcher(list: { AppSwitcher.openApps(in: coordinator.folders) })
        updateSwitcher()
        if coordinator.folders.isEmpty || !DockInspector.isTrusted || openedByUser(notification) {
            window?.show()
        }
    }

    /// Not at login, and not by a click on a folder.
    private func openedByUser(_ launch: Notification) -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin =
            event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
        let isDefault = launch.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool
        return !atLogin && isDefault != false
    }

    func applicationWillTerminate(_: Notification) {
        switcher?.shortcut = .off
        window?.model.flush()
        session?.finish()
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        window?.show()
        return false
    }

    func application(_: NSApplication, open urls: [URL]) {
        for id in urls.compactMap(NestURL.folderID) where coordinator?.folder(id) != nil {
            popup?.requested(id)
        }
    }

    func showSettings() {
        guard let coordinator else { return }
        if settings == nil {
            let view = SettingsView(
                coordinator: coordinator, onRequestAccess: DragWatcher.requestPermission)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Nest Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    @objc private func drainInbox() {
        guard let session else { return }
        attempt { try coordinator?.drainInbox { try session.edit($0, $1) } }
    }

    /// What the Dock icon will look like if `dragged` is dropped on `target`.
    private func preview(_ target: URL, _ dragged: URL) -> NSImage {
        let folder = session?.folder(at: target)
        let inside = folder?.apps.compactMap { $0.resolvedURL() }
        let new = inside?.contains { $0.path == dragged.path } == true ? [] : [dragged]
        return FolderIcon.render(
            apps: (inside ?? [target]) + new, style: folder?.style ?? FolderStyle(), size: 512)
    }

    private func dropped(_ dragged: URL, on target: URL, preview: DockCover) {
        guard let coordinator, let session else { return }
        var used = false
        attempt {
            if let folder = session.folder(at: target) {
                let covered = session.isCovered(folder.id)
                try session.edit(folder.id, preview: covered ? nil : preview) {
                    try coordinator.add([dragged], to: folder.id)
                }
                used = !covered && session.isCovered(folder.id)
            } else {
                let folder = try session.merge(dragged, onto: target, preview: preview)
                used = true
                popup?.show(folder.id, naming: true)
            }
            Task { await DockInspector.unpin(dragged) }
        } failed: {
            preview.hide()
        }
        if !used { preview.hide() }
    }

    private func attempt(_ work: () throws -> Void, failed: () -> Void = {}) {
        do { try work() } catch {
            failed()
            NSApp.presentError(error)
        }
    }
}
