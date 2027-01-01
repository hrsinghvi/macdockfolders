import AppKit
import NestCore

/// Keeps the Dock still while folders are being changed.
///
/// The Dock only learns of a change by restarting, which is anything but smooth. So during a
/// session changes are held back, and stale icons are covered with what they are going to be. The Dock restarts once, after the session, when nobody is looking.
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
    /// While Nest's window is in use, changes wait, except to whether a folder is in the Dock.
    var windowInUse = false { didSet { if windowInUse { start() } } }
    private var committing = false
    /// Set after the Dock could not be changed. The user is told once.
    private var retryAt: Date?
    /// Building a folder app runs the run loop, and so the timer, in the middle of a change.
    private var changing = false

    /// `onClick` gets clicks on covered icons; the Dock would open the app underneath.
    init(coordinator: Coordinator, onClick: @escaping (UUID) -> Void) {
        self.coordinator = coordinator
        self.onClick = onClick
        DockHiding.recover()
    }

    /// Goes on with changes from before Nest last ended, or from its start.
    func resume() {
        if coordinator.hasHeldEdits { start() }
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

    func popupOpened() {
        popupOpen = true
        start()
    }

    func popupClosed() { popupOpen = false }

    /// Turns the drag's preview into the cover of the new folder.
    func merge(_ dragged: URL, onto target: URL, preview: DockCover) throws -> Folder {
        start()
        changing = true
        defer { changing = false }
        let folder = try coordinator.makeFolder(target: target, dragged: dragged)
        stale[folder.id] = Stale(tile: target, cover: preview)
        watchClicks()
        return folder
    }

    /// Makes a change to a folder, and shows it on the folder's icon.
    func edit(_ id: UUID, preview: DockCover? = nil, _ change: () throws -> Void) throws {
        guard let before = coordinator.folder(id) else { return try change() }
        start()
        let tile = tile(of: before)
        let wasInDock = coordinator.isInDock(before)
        changing = true
        defer { changing = false }
        try change()
        guard let after = coordinator.folder(id), coordinator.isInDock(after) else {
            stale.removeValue(forKey: id)?.cover?.hide()
            return
        }
        // Not in the Dock before: there is no icon to cover.
        guard wasInDock else { return }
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

    /// Drags an app out of a folder, to where it is dropped in the Dock or onto another folder.
    /// Dropped anywhere else, it stays in its folder. False when it can't be dragged.
    func dragOut(
        _ app: AppRef, of id: UUID, dissolving: Bool, moved: ((CGPoint) -> Void)? = nil,
        finished: @escaping ((any Error)?) -> Void
    ) -> Bool {
        guard let folder = coordinator.folder(id), let file = app.resolvedURL(),
            // The app's own icon stands in for the new folder: the Dock would move that.
            tile(of: folder).path != file.standardizedFileURL.path
        else { return false }
        let drop = { [self] (_: URL, end: DockDrag.End) -> Void in
            Task {
                guard let place = await destination(of: file, end, from: id) else {
                    return finished(nil)
                }
                do {
                    let remove = { [self] in
                        try edit(id) {
                            try coordinator.remove(app, from: id, dissolving: dissolving, to: place)
                        }
                    }
                    // The other folder's icon changes too.
                    if case .folder(let other) = place {
                        try edit(other, remove)
                    } else {
                        try remove()
                    }
                    finished(nil)
                } catch { finished(error) }
            }
        }
        let drag = DockDrag(
            accepts: { [self] in self.folder(at: $0) != nil }, onMove: moved, onEnd: drop)
        drag.start(file, takingOver: NSApp.currentEvent?.window ?? NSApp.keyWindow)
        return true
    }

    private func destination(of app: URL, _ end: DockDrag.End, from id: UUID) async
        -> Coordinator.Destination?
    {
        switch end {
        case .cancelled: return nil
        case .onIcon(let icon):
            guard let folder = folder(at: icon) else { return .dock(next: icon, byDock: false) }
            return folder.id == id ? nil : .folder(folder.id)
        case .taken(let point):
            // Folder apps accept apps themselves.
            if let icon = DockInspector.items().first(where: { $0.frame.contains(point) }),
                let folder = folder(at: icon.url)
            {
                return folder.id == id ? nil : .folder(folder.id)
            }
            // Other apps take files too, so see whether it is in the Dock now.
            guard DockInspector.isNear(point) else { return nil }
            for _ in 0..<20 {
                let icons = DockInspector.items()
                if let index = icons.firstIndex(where: {
                    $0.url.path == app.standardizedFileURL.path
                        && $0.frame.insetBy(dx: -$0.frame.width, dy: -$0.frame.height)
                            .contains(point)
                }) {
                    let next = icons.dropFirst(index + 1).first?.url
                    return .dock(next: next, byDock: true)
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return nil
        }
    }

    static func icon(of folder: Folder) -> NSImage {
        FolderIcon.render(
            apps: folder.apps.compactMap { $0.resolvedURL() }, style: folder.style, size: 512)
    }

    /// Applies everything now, for when Nest quits. What fails is tried again at the next start.
    func finish() {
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
        guard !popupOpen, !committing, !changing, NSEvent.pressedMouseButtons == 0 else { return }
        if let retryAt, retryAt > .now { return }
        if coordinator.wantsDockNow { return commit() }
        guard !windowInUse else { return }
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
        do { try coordinator.releaseDock() } catch {
            // The changes and their covers stay.
            if retryAt == nil { Task { NSApp.presentError(error) } }
            retryAt = .now + 30
            committing = false
            return
        }
        retryAt = nil
        if windowInUse { coordinator.holdDock() }
        // Edits made while the Dock restarts belong to the next commit.
        let done = stale
        stale = [:]
        tap = nil
        Task {
            await waitForDock(done.keys.compactMap(coordinator.folder).filter(coordinator.isInDock))
            for (id, old) in done {
                if let folder = coordinator.folder(id) {
                    old.cover?.finish(on: coordinator.appURL(folder).standardizedFileURL)
                } else {
                    old.cover?.hide()
                }
            }
            // `check` ends the session, unless there is more to do by now.
            committing = false
        }
    }

    private func waitForDock(_ folders: [Folder]) async {
        guard DockInspector.isTrusted else { return }
        let paths = Set(folders.map { coordinator.appURL($0).standardizedFileURL.path })
        for _ in 0..<100 {
            if paths.isSubset(of: DockInspector.items().map(\.url.path)) { return }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    private func end() {
        for old in stale.values { old.cover?.hide() }
        stale = [:]
        tap = nil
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
