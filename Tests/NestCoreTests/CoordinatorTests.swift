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
