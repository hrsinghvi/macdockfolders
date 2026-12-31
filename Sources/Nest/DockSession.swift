import AppKit
import NestCore

/// Keeps the Dock still while folders are being changed.
///
/// The Dock only learns of a change by restarting, which is anything but smooth. So during a
/// session changes are held back, the Dock is kept from hiding, and stale icons are covered with
/// what they are going to be. The Dock restarts once, after the session, when nobody is looking.
final class DockSession {
    private struct Stale {
        /// The Dock icon standing where the folder is or will be. After a merge, an app's.
        let tile: URL
        var cover: DockCover?
    }

    private let coordinator: Coordinator
    private let onClick: (UUID) -> Void
    private var stale: [UUID: Stale] = [:]
    private var timer: Timer?
    private var tap: ClickTap?
    private var popupOpen = false
    /// While Nest's window is in use, changes collect there. Nobody waits for the Dock then.
    var windowInUse = false { didSet { if windowInUse { start() } } }
    private var committing = false

    /// `onClick` gets clicks on covered icons; the Dock would open the app underneath.
    init(coordinator: Coordinator, onClick: @escaping (UUID) -> Void) {
        self.coordinator = coordinator
        self.onClick = onClick
        DockHiding.recover()
    }

    // MARK: Which icon is which

    func folder(at icon: URL) -> Folder? {
        if let id = stale.first(where: { $0.value.tile.path == icon.path })?.key {
            return coordinator.folder(id)
        }
        return coordinator.folder(at: icon)
    }

    func tile(of folder: Folder) -> URL {
        stale[folder.id]?.tile ?? coordinator.appURL(folder).standardizedFileURL
    }

    func isCovered(_ id: UUID) -> Bool { stale[id]?.cover != nil }

    // MARK: Session

    func popupOpened(inDock: Bool) {
        popupOpen = true
        start()
        if inDock { DockHiding.pause() }
    }

    func popupClosed() { popupOpen = false }

    /// Turns the drag's preview into the cover of the new folder.
    func merge(_ dragged: URL, onto target: URL, preview: DockCover) throws -> Folder {
        start()
        DockHiding.pause()
        let folder = try coordinator.makeFolder(target: target, dragged: dragged)
        stale[folder.id] = Stale(tile: target, cover: preview)
        watchClicks()
        return folder
    }

    /// Makes a change to a folder, and shows it on the folder's icon.
    func edit(_ id: UUID, preview: DockCover? = nil, _ change: () throws -> Void) throws {
        guard let before = coordinator.folder(id) else { return try change() }
        start()
        if preview != nil { DockHiding.pause() }
        let tile = tile(of: before)
        try change()
        guard let after = coordinator.folder(id) else {
            stale.removeValue(forKey: id)?.cover?.hide()
            return
        }
        let sameIcon = after.hasSameIcon(as: before)
        if sameIcon && after.name == before.name { return }
        var cover = stale[id]?.cover
        if !sameIcon {
            let image = Self.icon(of: after)
            if let cover {
                cover.update(image)
            } else if let preview {
                cover = preview
            } else {
                cover = DockCover()
                cover?.cover(tile, with: image)
            }
        }
        stale[id] = Stale(tile: tile, cover: cover)
        watchClicks()
    }

    static func icon(of folder: Folder) -> NSImage {
        FolderIcon.render(
            apps: folder.apps.compactMap { $0.resolvedURL() }, style: folder.style, size: 512)
    }

    /// Applies everything now, for when Nest quits.
    func finish() {
        DockHiding.resume()
        try? coordinator.releaseDock()
    }

    private func start() {
        coordinator.holdDock()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func check() {
        guard !popupOpen, !windowInUse, !committing, NSEvent.pressedMouseButtons == 0 else {
            return
        }
        if DockHiding.isPaused { return DockHiding.resume() }
        guard coordinator.hasHeldEdits else { return end() }
        // Still pointing at the Dock: there may be more to come.
        let busy =
            DockHiding.isOn
            ? DockInspector.items().contains { icon in
                NSScreen.screens.contains { $0.frame.intersects(icon.frame) }
            }
            : DockInspector.isTrusted && DockInspector.isNear(NSEvent.mouseLocation)
        if !busy { commit() }
    }

    private func commit() {
        committing = true
        DockHiding.settle()
        do { try coordinator.releaseDock() } catch {
            Task { NSApp.presentError(error) }
        }
        let done = stale
        Task {
            await waitForDock(done.keys.compactMap(coordinator.folder).filter(coordinator.isInDock))
            for (id, old) in done {
                if let folder = coordinator.folder(id) {
                    old.cover?.finish(on: coordinator.appURL(folder).standardizedFileURL)
                } else {
                    old.cover?.hide()
                }
            }
            committing = false
            end()
        }
    }

    private func waitForDock(_ folders: [Folder]) async {
        let paths = Set(folders.map { coordinator.appURL($0).standardizedFileURL.path })
        for _ in 0..<100 {
            if paths.isSubset(of: DockInspector.items().map(\.url.path)) { return }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    private func end() {
        stale = [:]
        tap = nil
        // A popup may have been opened while the Dock was restarting.
        guard !popupOpen, !windowInUse else { return coordinator.holdDock() }
        timer?.invalidate()
        timer = nil
        do { try coordinator.releaseDock() } catch { NSApp.presentError(error) }
    }

    private func watchClicks() {
        guard tap == nil else { return }
        tap = ClickTap { [weak self] point in
            guard let self, DockInspector.isNear(point),
                let icon = DockInspector.items().first(where: { $0.frame.contains(point) }),
                let id = stale.first(where: { $0.value.tile.path == icon.url.path })?.key
            else { return nil }
            return { [weak self] in self?.onClick(id) }
        }
    }
}
