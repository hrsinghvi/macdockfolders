import Foundation
import NestCore
import Testing

@testable import Nest

private final class FakeDock: DockPreferences {
    var entries: [DockEntry]?
    var restarts = 0
    var failsToWrite = false
    init(_ urls: [URL]) { entries = urls.map(DockEditor.entry(for:)) }
    func read() -> [DockEntry]? { entries }
    func write(_ entries: [DockEntry]) throws {
        if failsToWrite { throw CocoaError(.fileWriteUnknown) }
        self.entries = entries
    }
    func restart() { restarts += 1 }
    var names: [String] {
        (entries ?? []).compactMap {
            DockEditor.url(of: $0)?.deletingPathExtension().lastPathComponent
        }
    }
}

private func app(_ name: String) -> URL { URL(filePath: "/System/Applications/\(name).app") }

/// Folders, real folder apps in a temporary directory, and a pretend Dock.
@MainActor private final class Sandbox {
    let root = URL.temporaryDirectory.appending(path: "nest-\(UUID().uuidString)")
    let dock = FakeDock(["Mail", "Notes", "Calendar", "Music"].map(app))
    let nest: Coordinator

    init() throws {
        nest = try Coordinator(
            support: root.appending(path: "support"), folderApps: root.appending(path: "apps"),
            stubBinary: URL(filePath: "/usr/bin/true"), prefs: dock)
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    var folderApps: [String] {
        (try? FileManager.default.contentsOfDirectory(
            atPath: root.appending(path: "apps").path)) ?? []
    }
}

@MainActor @Test func mergeTakesTargetsPlace() throws {
    let box = try Sandbox()
    let folder = try box.nest.makeFolder(target: app("Notes"), dragged: app("Music"))
    #expect(folder.apps.map(\.name) == ["Notes", "Music"])
    #expect(box.dock.names == ["Mail", "Folder", "Calendar"])
    #expect(box.folderApps == ["Folder.app"])
}

/// The Dock leaves an icon out of its list while it is dragged, then puts it back.
@MainActor @Test func draggedAppReturningToTheDockIsStillRemoved() throws {
    let box = try Sandbox()
    let all = box.dock.entries
    box.nest.holdDock()
    box.dock.entries = all?.dropLast()
    let id = try box.nest.makeFolder(target: app("Notes"), dragged: app("Music")).id
    box.dock.entries = Array(all!.dropFirst())
    try box.nest.add([app("Mail")], to: id)
    box.dock.entries = all
    try box.nest.releaseDock()
    #expect(box.dock.names == ["Folder", "Calendar"])
}

@MainActor @Test func failedMergeLeavesNothingBehind() throws {
    let box = try Sandbox()
    box.dock.failsToWrite = true
    #expect(throws: (any Error).self) {
        try box.nest.makeFolder(target: app("Notes"), dragged: app("Music"))
    }
    #expect(box.nest.folders.isEmpty && box.folderApps.isEmpty)
    #expect(box.dock.names == ["Mail", "Notes", "Calendar", "Music"])
}

@MainActor @Test func addRenameRemoveAndDissolve() throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    try box.nest.rename(id, to: "Work")
    #expect(box.dock.names == ["Work", "Calendar", "Music"])
    #expect(box.folderApps == ["Work.app"])

    try box.nest.add([app("Music")], to: id)
    #expect(box.dock.names == ["Work", "Calendar"])
    let restarts = box.dock.restarts
    try box.nest.add([app("Music")], to: id)
    #expect(box.dock.restarts == restarts)

    let mail = try #require(box.nest.folder(id)?.apps.first)
    try box.nest.remove(mail, from: id)
    #expect(Set(box.dock.names) == ["Work", "Mail", "Calendar"])
    let notes = try #require(box.nest.folder(id)?.apps.first)
    try box.nest.remove(notes, from: id)
    #expect(box.nest.folder(id) == nil && box.folderApps.isEmpty)
    #expect(Set(box.dock.names) == ["Notes", "Music", "Mail", "Calendar"])
}

@MainActor @Test func movingPastTheIconDoesNotRestartTheDock() throws {
    let box = try Sandbox()
    let apps = ["Mail", "Notes", "Calendar", "Music", "Maps", "Photos"].map(app)
    let id = try box.nest.makeFolder(name: "Six", apps: apps).id
    let restarts = box.dock.restarts
    try box.nest.move(in: id, from: 4, to: 5)
    #expect(box.dock.restarts == restarts)
    try box.nest.move(in: id, from: 0, to: 5)
    #expect(box.dock.restarts == restarts + 1)
}

@MainActor @Test func foldersFinderAndDuplicatesCannotBeFoldered() throws {
    let box = try Sandbox()
    let folder = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes"))
    let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")
    for bad in [box.nest.appURL(folder), finder, app("Music")] {
        #expect(throws: NestError.self) {
            try box.nest.makeFolder(target: app("Music"), dragged: bad)
        }
    }
}

@MainActor @Test func inboxAddsAppsAndIsEmptied() throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    let inbox = box.root.appending(path: "support/inbox")
    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    let request = AddRequest(folder: id, paths: [app("Music").path, "/etc/hosts"])
    try JSONEncoder().encode(request).write(to: inbox.appending(path: "a.json"))
    try Data("junk".utf8).write(to: inbox.appending(path: "b.json"))
    try box.nest.drainInbox()
    #expect(box.nest.folder(id)?.apps.map(\.name) == ["Mail", "Notes", "Music"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path).isEmpty)
}

@MainActor @Test func foldersCanBeDeletedAndPinnedAgain() throws {
    let box = try Sandbox()
    let folder = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes"))
    #expect(box.nest.isInDock(folder))
    box.dock.entries?.removeFirst()
    #expect(!box.nest.isInDock(folder))
    try box.nest.addToDock(folder.id)
    #expect(box.nest.isInDock(folder))
    try box.nest.delete(folder.id)
    #expect(box.dock.names == ["Calendar", "Music"])
    #expect(box.nest.folders.isEmpty && box.folderApps.isEmpty)
}

@MainActor @Test func reusedFolderNameGetsItsOwnBundleID() throws {
    let box = try Sandbox()
    let first = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes"))
    try box.nest.delete(first.id)
    let second = try box.nest.makeFolder(target: app("Calendar"), dragged: app("Music"))
    let tile = box.dock.entries?.first?["tile-data"] as? [String: Any]
    #expect(tile?["bundle-identifier"] as? String == "dev.nest.folder.\(second.id)")
}

@MainActor @Test func restorePutsBackTheOriginalDock() throws {
    let box = try Sandbox()
    try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes"))
    try box.nest.makeFolder(target: app("Calendar"), dragged: app("Music"))
    try box.nest.restoreDock()
    #expect(box.dock.names == ["Mail", "Notes", "Calendar", "Music"])
    #expect(box.nest.folders.isEmpty && box.folderApps.isEmpty)
}

@MainActor @Test func leftoverFolderAppIsNotInTheWay() throws {
    let box = try Sandbox()
    for name in ["Folder", "Work"] {
        try FileManager.default.createDirectory(
            at: box.root.appending(path: "apps/\(name).app"), withIntermediateDirectories: true)
    }
    let folder = try box.nest.makeFolder(target: app("Notes"), dragged: app("Music"))
    #expect(folder.name == "Folder 2")
    try box.nest.rename(folder.id, to: "Work")
    #expect(box.nest.folders.map(\.name) == ["Work 2"])
    #expect(box.dock.names == ["Mail", "Work 2", "Calendar"])
}

@MainActor @Test func folderCanBePlacedInTheDock() throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    try box.nest.addToDock(id, at: app("Music"))
    #expect(box.dock.names == ["Calendar", "Folder", "Music"])
    try box.nest.addToDock(id)
    #expect(box.dock.names == ["Calendar", "Music", "Folder"])
}

@MainActor @Test func windowFoldersCanBeEmptyAndLeaveTheDock() throws {
    let box = try Sandbox()
    let id = try box.nest.makeEmptyFolder(name: "Work").id
    #expect(throws: NestError.self) { try box.nest.addToDock(id) }
    try box.nest.add([app("Mail"), app("Notes")], to: id)
    #expect(box.dock.names == ["Calendar", "Music"])
    try box.nest.addToDock(id)
    var style = FolderStyle()
    style.tint = Tint.presets[0].tint
    try box.nest.setStyle(style, of: id)
    #expect(box.dock.names == ["Calendar", "Music", "Work"])
    try box.nest.removeFromDock(id)
    #expect(box.dock.names == ["Calendar", "Music"] && box.nest.folders.count == 1)
    for app in box.nest.folders[0].apps {
        try box.nest.remove(app, from: id, dissolving: false)
    }
    #expect(box.nest.folders.count == 1 && box.dock.names == ["Calendar", "Music"])
}

@MainActor @Test func dockedFollowsTheDock() throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    #expect(box.nest.docked == [id])
    box.nest.holdDock()
    try box.nest.removeFromDock(id)
    #expect(box.nest.docked.isEmpty)
    try box.nest.addToDock(id)
    try box.nest.releaseDock()
    #expect(box.nest.docked == [id])
    box.dock.entries?.removeAll { DockEditor.url(of: $0)?.lastPathComponent == "Folder.app" }
    box.nest.checkDock()
    #expect(box.nest.docked.isEmpty)
}

/// Nest's window on two folders that are not in the Dock, so nothing looks at the real one.
@MainActor private func makeWindow(_ box: Sandbox) throws -> (WindowModel, UUID, UUID) {
    let first = try box.nest.makeEmptyFolder(name: "One").id
    let second = try box.nest.makeEmptyFolder(name: "Two").id
    let session = DockSession(coordinator: box.nest) { _ in }
    return (WindowModel(coordinator: box.nest, session: session), first, second)
}

@MainActor @Test func styleShowsAtOnceAndIsSavedOnce() async throws {
    let box = try Sandbox()
    let (window, id, _) = try makeWindow(box)
    #expect(window.selection == .folder(id))
    for step in 1...9 { window.setStyle(\.strength, to: Double(step) / 10, of: id) }
    #expect(window.folder?.style.strength == 0.9)
    #expect(box.nest.folder(id)?.style.strength == 0.5)

    // Another option changed elsewhere meanwhile is kept.
    var other = FolderStyle()
    other.grid = 4
    try box.nest.setStyle(other, of: id)
    #expect(window.folder?.style.grid == 4)
    // Longer while someone holds the mouse button down.
    for _ in 0..<200 where box.nest.folder(id)?.style.strength != 0.9 {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(box.nest.folder(id)?.style.strength == 0.9)
    #expect(box.nest.folder(id)?.style.grid == 4)
}

/// Saving runs the run loop while the folder app is built, so the window is drawn meanwhile.
@MainActor @Test func newLookAndNameStayWhileTheyAreSaved() throws {
    let box = try Sandbox()
    let (window, id, _) = try makeWindow(box)
    try box.nest.add([app("Mail"), app("Notes")], to: id)
    let tint = Tint.presets[0].tint
    window.setStyle(\.tint, to: tint, of: id)
    window.typeName("Work", of: id)
    var tints: [Tint?] = []
    var names: [String] = []
    let timer = Timer(timeInterval: 0.001, repeats: true) { _ in
        MainActor.assumeIsolated {
            tints.append(window.folder?.style.tint)
            names.append(window.name)
        }
    }
    RunLoop.main.add(timer, forMode: .common)
    window.flush()
    timer.invalidate()
    #expect(!tints.isEmpty && tints.allSatisfy { $0 == tint })
    #expect(names.allSatisfy { $0 == "Work" })
    #expect(box.nest.folder(id)?.style.tint == tint && box.nest.folder(id)?.name == "Work")
}

@MainActor @Test func switchingFoldersSavesTheOneBefore() throws {
    let box = try Sandbox()
    let (window, one, two) = try makeWindow(box)
    window.setStyle(\.tint, to: Tint.presets[0].tint, of: one)
    window.typeName("Work", of: one)
    window.select(two)
    #expect(box.nest.folder(one)?.name == "Work")
    #expect(box.nest.folder(one)?.style.tint == Tint.presets[0].tint)
    #expect(window.name == "Two" && window.folder?.style == FolderStyle())

    // A control of the folder before reports late.
    window.setStyle(\.grid, to: 4, of: one)
    window.typeName("Late", of: one)
    window.flush()
    #expect(box.nest.folders.map(\.name) == ["Work", "Two"])
    #expect(box.nest.folders.allSatisfy { $0.style.grid == 2 })
}

@MainActor @Test func deletedFolderTakesItsEditsAlong() throws {
    let box = try Sandbox()
    let (window, one, two) = try makeWindow(box)
    window.setStyle(\.grid, to: 3, of: one)
    window.typeName("Gone", of: one)
    window.delete(one)
    #expect(window.selection == .folder(two) && window.error == nil)
    #expect(box.nest.folders.map(\.name) == ["Two"])
    window.delete(two)
    #expect(window.selection == nil)
}

@MainActor @Test func leavingTheWindowSavesAndRestartsTheDockOnce() throws {
    let box = try Sandbox()
    let id = try box.nest.makeEmptyFolder().id
    let session = DockSession(coordinator: box.nest) { _ in }
    let window = WindowModel(coordinator: box.nest, session: session)
    window.setInUse(true)
    window.add([app("Mail"), app("Notes")], to: id)
    #expect(box.nest.docked == [id])
    window.keepInDock(false, id)
    window.keepInDock(true, id)
    window.setStyle(\.icon, to: .emoji("⭐️"), of: id)
    #expect(box.dock.restarts == 0)
    window.setInUse(false)
    #expect(box.nest.folder(id)?.style.icon == .emoji("⭐️"))
    session.finish()
    #expect(box.dock.restarts == 1)
    #expect(box.dock.names == ["Calendar", "Music", "Folder"])
}

@Test func onlyRealEmojiCount() {
    #expect("⭐️👩‍💻🇨🇭😀".filter(\.isEmoji).count == 4)
    #expect("a1#é ".filter(\.isEmoji).isEmpty)
}

@MainActor @Test func keepInDockReachesTheDockWhileTheWindowIsInUse() async throws {
    let box = try Sandbox()
    let id = try box.nest.makeEmptyFolder().id
    let session = DockSession(coordinator: box.nest) { _ in }
    let window = WindowModel(coordinator: box.nest, session: session)
    try box.nest.add([app("Mail"), app("Notes")], to: id)
    let restarts = box.dock.restarts
    window.setInUse(true)
    window.keepInDock(true, id)
    for _ in 0..<200 where box.dock.restarts == restarts {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(box.dock.names == ["Calendar", "Music", "Folder"])
    // Anything else waits again.
    window.delete(id)
    try await Task.sleep(for: .milliseconds(400))
    #expect(box.dock.restarts == restarts + 1)
    session.finish()
    #expect(box.dock.names == ["Calendar", "Music"])
}

@MainActor @Test func appDroppedOnItsOwnFolderLeavesTheDock() throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    box.dock.entries?.append(DockEditor.entry(for: app("Notes")))
    try box.nest.add([app("Notes")], to: id)
    #expect(box.dock.names == ["Folder", "Calendar", "Music"])
    #expect(box.nest.folder(id)?.apps.count == 2)
}

@MainActor @Test func appDraggedOutGoesWhereItWasDropped() throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Notes"), dragged: app("Music")).id
    try box.nest.add([app("Chess")], to: id)
    let folder = try #require(box.nest.folder(id))
    try box.nest.remove(folder.apps[1], from: id, to: .dock(next: app("Mail"), byDock: false))
    #expect(box.dock.names == ["Music", "Mail", "Folder", "Calendar"])
    // The last app returns to the folder's place, the dragged one doesn't.
    try box.nest.remove(folder.apps[0], from: id, to: .dock(next: nil, byDock: false))
    #expect(box.dock.names == ["Music", "Mail", "Chess", "Calendar", "Notes"])
}

@MainActor @Test func appDraggedOntoAnotherFolderMovesThere() throws {
    let box = try Sandbox()
    let from = try box.nest.makeFolder(target: app("Notes"), dragged: app("Music"))
    let other = try box.nest.makeFolder(target: app("Mail"), dragged: app("Calendar")).id
    try box.nest.remove(from.apps[1], from: from.id, dissolving: false, to: .folder(other))
    #expect(box.nest.folder(from.id)?.apps.map(\.name) == ["Notes"])
    #expect(box.nest.folder(other)?.apps.map(\.name) == ["Mail", "Calendar", "Music"])
    #expect(!box.dock.names.contains("Music"))
}

/// Without it no folder app can be built, as on a full disk.
@MainActor private func withoutStub(_ box: Sandbox, _ work: () throws -> Void) throws {
    let apps = box.root.appending(path: "apps")
    let files = FileManager.default
    try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: apps.path)
    defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: apps.path) }
    try work()
}

@MainActor @Test(arguments: [false, true]) func failedChangeLosesNothing(held: Bool) throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    try box.nest.add([app("Music")], to: id)
    let before = box.nest.folders
    if held { box.nest.holdDock() }
    try withoutStub(box) {
        #expect(throws: (any Error).self) { try box.nest.remove(before[0].apps[0], from: id) }
        #expect(throws: (any Error).self) { try box.nest.rename(id, to: "Work") }
        #expect(throws: (any Error).self) { try box.nest.add([app("Calendar")], to: id) }
    }
    try box.nest.releaseDock()
    #expect(box.nest.folders == before && box.folderApps == ["Folder.app"])
    #expect(box.dock.names == ["Folder", "Calendar"])
}

@MainActor @Test(arguments: [false, true]) func lastDockIconIsNotDeleted(held: Bool) throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    box.dock.entries?.removeLast(2)
    if held { box.nest.holdDock() }
    #expect(throws: DockError.wouldEmpty) { try box.nest.delete(id) }
    #expect(throws: DockError.wouldEmpty) { try box.nest.removeFromDock(id) }
    try box.nest.releaseDock()
    #expect(box.nest.folders.count == 1 && box.folderApps == ["Folder.app"])
    #expect(box.dock.names == ["Folder"])
}

/// The Dock briefly has nothing left in between, which is fine.
@MainActor @Test func lastAppCanLeaveForTheDock() throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    box.dock.entries?.removeLast(2)
    box.nest.holdDock()
    let apps = box.nest.folders[0].apps
    try box.nest.remove(apps[0], from: id, dissolving: false, to: .dock(next: nil, byDock: false))
    try box.nest.remove(apps[1], from: id, dissolving: false, to: .dock(next: nil, byDock: false))
    try box.nest.releaseDock()
    #expect(box.dock.names == ["Mail", "Notes"])
}

@MainActor @Test func heldChangesSurviveFailuresAndQuitting() throws {
    let box = try Sandbox()
    box.nest.holdDock()
    try box.nest.makeFolder(target: app("Notes"), dragged: app("Music"))
    box.dock.failsToWrite = true
    #expect(throws: (any Error).self) { try box.nest.releaseDock() }
    #expect(box.nest.hasHeldEdits && box.dock.names == ["Mail", "Notes", "Calendar", "Music"])
    box.dock.failsToWrite = false

    func start() throws -> Coordinator {
        try Coordinator(
            support: box.root.appending(path: "support"),
            folderApps: box.root.appending(path: "apps"),
            stubBinary: URL(filePath: "/usr/bin/true"), prefs: box.dock)
    }
    let next = try start()
    #expect(next.hasHeldEdits)
    try next.releaseDock()
    #expect(box.dock.names == ["Mail", "Folder", "Calendar"])
    #expect(try !start().hasHeldEdits)
}

@MainActor @Test func folderOutsideTheDockKeepsItsAppsOutToo() throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    try box.nest.removeFromDock(id)
    try box.nest.rename(id, to: "Work")
    #expect(box.dock.names == ["Calendar", "Music"])
    try box.nest.remove(box.nest.folders[0].apps[0], from: id)
    #expect(box.nest.folders.isEmpty && box.dock.names == ["Calendar", "Music"])
}

@MainActor @Test func missingFolderAppIsBuiltAgain() throws {
    let box = try Sandbox()
    try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes"))
    _ = try box.nest.makeEmptyFolder(name: "Empty")
    try FileManager.default.removeItem(at: box.root.appending(path: "apps"))
    box.nest.updateFolderApps()
    #expect(box.folderApps == ["Folder.app"] && box.nest.hasHeldEdits)
    try box.nest.releaseDock()
    #expect(box.dock.names == ["Folder", "Calendar", "Music"])
}

@MainActor @Test func emptyFolderHasNoFolderApp() throws {
    let box = try Sandbox()
    let id = try box.nest.makeEmptyFolder().id
    try box.nest.rename(id, to: "Work")
    var style = FolderStyle()
    style.tint = Tint.presets[0].tint
    try box.nest.setStyle(style, of: id)
    #expect(box.folderApps.isEmpty && box.nest.folders[0].name == "Work")
}

@MainActor @Test func inboxWaitsForTheDock() throws {
    let box = try Sandbox()
    let id = try box.nest.makeFolder(target: app("Mail"), dragged: app("Notes")).id
    let inbox = box.root.appending(path: "support/inbox")
    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    try JSONEncoder().encode(AddRequest(folder: id, paths: [app("Music").path]))
        .write(to: inbox.appending(path: "a.json"))
    let restarts = box.dock.restarts
    try box.nest.drainInbox { _, change in
        box.nest.holdDock()
        try change()
    }
    #expect(box.nest.folders[0].apps.count == 3 && box.dock.restarts == restarts)
}

@MainActor @Test func emptyDockCanBeRestored() throws {
    let box = try Sandbox()
    box.dock.entries = []
    let id = try box.nest.makeEmptyFolder().id
    try box.nest.add([app("Mail"), app("Notes")], to: id)
    try box.nest.addToDock(id)
    try box.nest.restoreDock()
    #expect(box.dock.names.isEmpty && box.nest.folders.isEmpty)
}
