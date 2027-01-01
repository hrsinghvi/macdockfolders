import AppKit
import NestCore

/// Nest's menu bar icon. AppKit rather than `MenuBarExtra`, which won't say where its icon is, and
/// a folder opened from here hangs from that icon.
final class MenuBarItem: NSObject, NSMenuDelegate {
    private let coordinator: Coordinator
    private let onOpenFolder: (UUID, CGRect) -> Void
    private let onOpenNest: () -> Void
    private let onNewFolder: () -> Void
    private let onSettings: () -> Void
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    /// The icon on the screen where the menu was opened; every screen has its own copy.
    private var anchor = CGRect.zero
    private var drag: MenuDrag?
    private var isShown: Bool?

    init(
        coordinator: Coordinator, onOpenFolder: @escaping (UUID, CGRect) -> Void,
        onOpenNest: @escaping () -> Void, onNewFolder: @escaping () -> Void,
        onSettings: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.onOpenFolder = onOpenFolder
        self.onOpenNest = onOpenNest
        self.onNewFolder = onNewFolder
        self.onSettings = onSettings
        super.init()
        item.button?.image = NSImage(
            systemSymbolName: "square.grid.2x2", accessibilityDescription: "Nest")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        drag = MenuDrag(
            menu: menu,
            file: { [weak coordinator] entry in
                guard let coordinator, let id = entry.representedObject as? UUID,
                    let folder = coordinator.folder(id), !folder.apps.isEmpty
                else { return nil }
                let app = coordinator.appURL(folder)
                return FileManager.default.fileExists(atPath: app.path) ? app : nil
            },
            onDrop: { [weak coordinator] file, icon in
                guard let coordinator, let folder = coordinator.folder(at: file) else { return }
                do { try coordinator.addToDock(folder.id, at: icon) } catch {
                    NSApp.presentError(error)
                }
            })
        UserDefaults.standard.register(defaults: ["showMenuBarIcon": true])
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateVisibility),
            name: UserDefaults.didChangeNotification, object: nil)
        updateVisibility()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if !DockInspector.isTrusted {
            add("Turn On Drag to Merge…", #selector(openNest), to: menu)
            menu.addItem(.separator())
        }
        for folder in coordinator.folders {
            let entry = add(folder.name, #selector(openFolder), to: menu)
            entry.representedObject = folder.id
            let icon = NSWorkspace.shared.icon(forFile: coordinator.appURL(folder).path)
            icon.size = NSSize(width: 20, height: 20)
            entry.image = icon
            entry.toolTip = "Click to open, or drag to the Dock"
        }
        if !coordinator.folders.isEmpty { menu.addItem(.separator()) }
        add("Open Nest", #selector(openNest), to: menu)
        add("New Folder", #selector(newFolder), to: menu)
        add("Settings…", #selector(openSettings), key: ",", to: menu)
        menu.addItem(.separator())
        add("Quit Nest", #selector(quit), key: "q", to: menu)
    }

    func menuDidClose(_: NSMenu) { drag?.menuClosed() }

    func menuWillOpen(_: NSMenu) {
        drag?.menuOpened()
        let mouse = NSEvent.mouseLocation
        let own = item.button?.window?.frame ?? .zero
        if own.insetBy(dx: -1, dy: -1).contains(mouse) {
            anchor = own
        } else if let screen = NSScreen.screens.first(where: {
            NSMouseInRect(mouse, $0.frame, false)
        }) {
            let height = screen.frame.maxY - screen.visibleFrame.maxY
            anchor = CGRect(
                x: mouse.x - own.width / 2, y: screen.frame.maxY - height, width: own.width,
                height: height)
        }
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, key: String = "", to menu: NSMenu)
        -> NSMenuItem
    {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        entry.target = self
        return entry
    }

    @objc private func updateVisibility() {
        let show = UserDefaults.standard.bool(forKey: "showMenuBarIcon")
        // Not `item.isVisible`: setting that changes the defaults too, before it has the new value.
        guard isShown != show else { return }
        isShown = show
        item.isVisible = show
    }

    @objc private func openFolder(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        onOpenFolder(id, anchor)
    }

    @objc private func openNest() { onOpenNest() }
    @objc private func newFolder() { onNewFolder() }
    @objc private func openSettings() { onSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}
