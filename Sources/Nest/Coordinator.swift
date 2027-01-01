import AppKit
import NestCore
import Observation

enum NestError: LocalizedError {
    case needsTwoApps, emptyFolder

    var errorDescription: String? {
        switch self {
        case .needsTwoApps: "A folder needs at least two different apps."
        case .emptyFolder: "Put an app in the folder first."
        }
    }
}

/// The only place that changes folders, folder apps and the Dock together.
@Observable
final class Coordinator {
    private(set) var folders: [Folder] = [] { didSet { checkDock() } }
    /// Folders in the Dock, counting changes that are held back. For views: `isInDock` reads the
    /// Dock's list, which can't be observed.
    private(set) var docked: Set<UUID> = []

    @ObservationIgnored private let store: FolderStore
    @ObservationIgnored private let stubs: StubBuilder
    @ObservationIgnored private let dock: DockEditor
    @ObservationIgnored private let inbox: URL
    @ObservationIgnored private let folderApps: URL

    init(
        support: URL = NestPaths.support, folderApps: URL = NestPaths.folderApps,
        stubBinary: URL = Bundle.main.bundleURL.appending(path: "Contents/Resources/NestStub"),
        prefs: any DockPreferences = SystemDockPreferences()
    ) throws {
        store = try FolderStore(directory: support)
        stubs = StubBuilder(directory: folderApps, stubBinary: stubBinary)
        dock = DockEditor(prefs: prefs, backups: support.appending(path: "backups"))
        inbox = support.appending(path: "inbox")
        self.folderApps = folderApps
        folders = store.folders
        checkDock()
    }

    /// Notices folders the user moved in or out of the Dock.
    func checkDock() {
        let now = Set(folders.filter(isInDock).map(\.id))
        if now != docked { docked = now }
    }

    /// Until `releaseDock()`, changes are saved but the Dock itself stays as it is.
    func holdDock() { dock.hold() }
    func releaseDock() throws {
        wantsDockNow = false
        try dock.release()
    }
    var hasHeldEdits: Bool { dock.hasHeldEdits }
    /// The user put a folder in the Dock or took it out, and is waiting to see that happen.
    @ObservationIgnored private(set) var wantsDockNow = false

    /// Rebuilds folder apps that an older Nest made, or that are gone.
    func updateFolderApps() {
        for folder in folders where !folder.apps.isEmpty {
            let isMissing = !stubs.exists(folder.id)
            guard isMissing || stubs.isOutdated(folder.id),
                let app = try? stubs.build(folder)
            else { continue }
            // The Dock doesn't notice an update: name, place and icon stay the same. But it shows
            // a question mark for an app that was gone, until it gets a new entry.
            if isMissing && isInDock(folder) {
                holdDock()
                try? dock.apply(removing: [app], inserting: [app], at: app)
            }
        }
    }

    /// All or nothing: when a change fails halfway, folders, their apps and the Dock stay as they
    /// were. Otherwise an app could end up neither in its folder nor in the Dock.
    private func change<Result>(_ work: () throws -> Result) throws -> Result {
        let before = store.folders
        defer { folders = store.folders }
        do { return try dock.allOrNothing(work) } catch {
            let failed = store.folders
            try? store.restore(before)
            for folder in failed where !before.contains(where: { $0.id == folder.id }) {
                try? stubs.delete(folder.id)
            }
            for folder in before where !folder.apps.isEmpty && !failed.contains(folder) {
                _ = try? stubs.build(folder)
            }
            throw error
        }
    }

    func folder(_ id: UUID) -> Folder? { folders.first { $0.id == id } }

    func folder(at url: URL) -> Folder? {
        folders.first { appURL($0).standardizedFileURL.path == url.standardizedFileURL.path }
    }

    func appURL(_ folder: Folder) -> URL {
        folderApps.appending(path: "\(folder.name).app", directoryHint: .isDirectory)
    }

    @discardableResult
    func makeFolder(target: URL, dragged: URL) throws -> Folder {
        try makeFolder(name: "Folder", apps: [target, dragged], at: target)
    }

    @discardableResult
    func makeFolder(name: String, apps: [URL]) throws -> Folder {
        try makeFolder(name: name, apps: apps, at: apps.first)
    }

    /// An empty folder, not in the Dock yet.
    func makeEmptyFolder(name: String = "Folder") throws -> Folder {
        defer { folders = store.folders }
        return try store.create(name: freeName(name), apps: [])
    }

    private func makeFolder(name: String, apps: [URL], at anchor: URL?) throws -> Folder {
        let refs = usable(apps)
        guard Set(refs.map(\.path)).count >= 2 else { throw NestError.needsTwoApps }
        return try change {
            let folder = try store.create(name: freeName(name), apps: refs)
            let stub = try stubs.build(folder)
            try dock.apply(
                removing: pinned(refs), inserting: [stub],
                at: anchor.flatMap(AppRef.init(url:)).flatMap { pinned([$0]).first })
            return folder
        }
    }

    func add(_ apps: [URL], to id: UUID) throws {
        guard let before = folder(id) else { throw FolderStoreError.unknownFolder(id) }
        let dropped = usable(apps)
        let new = dropped.filter { app in !before.apps.contains { $0.isSame(as: app) } }
        try change {
            for app in new { try store.add(app, to: id) }
            // Also those that were in the folder already: the Dock pins an icon where it is
            // dropped.
            try refresh(id, since: before, removing: pinned(dropped))
        }
    }

    func setStyle(_ style: FolderStyle, of id: UUID) throws {
        guard let before = folder(id) else { throw FolderStoreError.unknownFolder(id) }
        guard before.style != style else { return }
        try change {
            try store.setStyle(style, of: id)
            try refresh(id, since: before)
        }
    }

    /// Where an app goes that is taken out of a folder.
    enum Destination {
        case besideFolder
        /// In front of `next`, or at the end. `byDock` when the Dock put it there itself.
        case dock(next: URL?, byDock: Bool)
        case folder(UUID)
    }

    /// Dissolves the folder at one app left, unless `dissolving` is false: then it can become
    /// empty, and leaves the Dock if it does.
    func remove(
        _ app: AppRef, from id: UUID, dissolving: Bool = true, to place: Destination = .besideFolder
    ) throws {
        guard let before = folder(id) else { throw FolderStoreError.unknownFolder(id) }
        try change { try remove(app, from: before, dissolving: dissolving, to: place) }
    }

    private func remove(
        _ app: AppRef, from before: Folder, dissolving: Bool, to place: Destination
    ) throws {
        let id = before.id
        let isLast = before.apps == [app]
        // Apps of a folder that isn't in the Dock don't go there either.
        let pinned = isInDock(before)
        func returning(_ apps: [AppRef]) -> [URL] {
            var apps = apps
            guard pinned else { return [] }
            if case .besideFolder = place {} else { apps.removeAll { $0.path == app.path } }
            return apps.compactMap { $0.resolvedURL() }
        }
        guard dissolving else {
            let returned = returning(try store.remove(app, from: id, dissolving: false))
            if isLast {
                let stub = appURL(before)
                try dock.apply(removing: [stub], inserting: returned, at: stub)
                try stubs.delete(id)
            } else {
                try refresh(id, since: before, inserting: returned)
            }
            return try put(app, place)
        }
        let returned = returning(try store.remove(app, from: id))
        if store.folders.contains(where: { $0.id == id }) {
            try refresh(id, since: before, inserting: returned)
        } else {
            let stub = appURL(before)
            try dock.apply(removing: [stub], inserting: returned, at: stub)
            try stubs.delete(id)
        }
        try put(app, place)
    }

    private func put(_ app: AppRef, _ place: Destination) throws {
        guard let url = app.resolvedURL() else { return }
        switch place {
        case .besideFolder: break
        case .dock(let next, let byDock): try dock.place(url, before: next, byDock: byDock)
        case .folder(let id):
            folders = store.folders
            try add([url], to: id)
        }
    }

    func rename(_ id: UUID, to name: String) throws {
        guard let before = folder(id), before.name != name else { return }
        try change {
            try store.rename(id, to: freeName(name, except: before.name))
            // An empty folder has no app.
            guard let after = store.folders.first(where: { $0.id == id }),
                after.name != before.name, !after.apps.isEmpty
            else { return }
            let old = appURL(before)
            let wasInDock = isInDock(before)
            let stub = try stubs.build(after)
            try dock.apply(removing: [old], inserting: wasInDock ? [stub] : [], at: old)
        }
    }

    func move(in id: UUID, from: Int, to: Int) throws {
        guard let before = folder(id) else { throw FolderStoreError.unknownFolder(id) }
        try change {
            try store.move(in: id, from: from, to: to)
            try refresh(id, since: before)
        }
    }

    /// Deletes the folder. Its apps stay installed but do not go back to the Dock.
    func delete(_ id: UUID) throws {
        guard let folder = folder(id) else { return }
        try change {
            try dock.apply(removing: [appURL(folder)], inserting: [], at: nil)
            try store.delete(id)
            try stubs.delete(id)
        }
    }

    func isInDock(_ folder: Folder) -> Bool {
        let path = appURL(folder).standardizedFileURL.path
        return dockURLs.contains { $0.path == path }
    }

    /// Pins the folder in the place of `icon`, or at the end. Moves it if it is in the Dock already.
    /// Not `promptly` lets a Dock that is held wait for the end of the session.
    func addToDock(_ id: UUID, at icon: URL? = nil, promptly: Bool = true) throws {
        guard let folder = folder(id) else { return }
        guard !folder.apps.isEmpty else { throw NestError.emptyFolder }
        defer { checkDock() }
        try change {
            let app = try stubs.build(folder)
            try dock.apply(removing: [app], inserting: [app], at: icon)
        }
        if promptly { wantsDockNow = hasHeldEdits }
    }

    /// Keeps the folder, but not in the Dock.
    func removeFromDock(_ id: UUID) throws {
        guard let folder = folder(id) else { return }
        defer { checkDock() }
        try change { try dock.apply(removing: [appURL(folder)], inserting: [], at: nil) }
        wantsDockNow = hasHeldEdits
    }

    /// Puts back the Dock from before Nest, then deletes every folder.
    func restoreDock() throws {
        defer { folders = store.folders }
        wantsDockNow = false
        try dock.restoreOriginal()
        for folder in store.folders {
            try stubs.delete(folder.id)
            try store.delete(folder.id)
        }
    }

    /// Handles apps that were dropped on folder apps. `edit` wraps each change to a folder.
    func drainInbox(edit: (UUID, () throws -> Void) throws -> Void = { try $1() }) throws {
        let files = FileManager.default
        let requests = (try? files.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil))
        for file in requests ?? [] where file.pathExtension == "json" {
            let request = try? JSONDecoder().decode(AddRequest.self, from: Data(contentsOf: file))
            try? files.removeItem(at: file)
            guard let request, folder(request.folder) != nil else { continue }
            try edit(request.folder) {
                try add(request.paths.map { URL(filePath: $0) }, to: request.folder)
            }
        }
    }

    /// Rebuilds the folder app only when its icon changed.
    private func refresh(
        _ id: UUID, since before: Folder, removing: [URL] = [], inserting: [URL] = []
    ) throws {
        guard let after = store.folders.first(where: { $0.id == id }) else { return }
        // Before building, which runs the run loop: windows would be drawn with the old folder.
        folders = store.folders
        let stub = appURL(after)
        let iconChanged =
            !after.apps.isEmpty && (!after.hasSameIcon(as: before) || before.apps.isEmpty)
        if iconChanged { try stubs.build(after) }
        // Entered anew, or the Dock keeps showing the old icon from its cache.
        let renewed = iconChanged && isInDock(after) ? [stub] : []
        try dock.apply(
            removing: removing + renewed, inserting: inserting + renewed, at: stub)
    }

    /// A name no folder has and no file in the way, such as a folder app left by an older Nest.
    private func freeName(_ name: String, except own: String? = nil) -> String {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folderApps.path)) ?? []
        let taken = files.map { ($0 as NSString).deletingPathExtension } + folders.map(\.name)
        return FolderStore.sanitized(name, existing: taken.filter { $0 != own })
    }

    private var dockURLs: [URL] {
        (dock.entries ?? []).compactMap { DockEditor.url(of: $0)?.standardizedFileURL }
    }

    /// The Dock's own entries for these apps. Safari has several paths, so an app that is not
    /// found by path is looked up by bundle id. An app that is not listed at all is still named:
    /// the Dock drops an icon from its list during a drag and puts it back shortly after.
    private func pinned(_ apps: [AppRef]) -> [URL] {
        let urls = dockURLs
        return apps.map { app in
            urls.first { $0.path == app.path }
                ?? urls.first {
                    app.bundleID != nil && Bundle(url: $0)?.bundleIdentifier == app.bundleID
                }
                ?? URL(filePath: app.path)
        }
    }

    /// Real apps only: not Finder, not Nest, not another folder.
    private func usable(_ apps: [URL]) -> [AppRef] {
        apps.compactMap(AppRef.init(url:)).filter {
            $0.bundleID != "com.apple.finder" && $0.bundleID != NestPaths.bundleID
                && folder(at: URL(filePath: $0.path)) == nil
        }
    }
}
