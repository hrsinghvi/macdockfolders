import Foundation
import Testing

@testable import NestCore

/// In-memory Dock: the real one is never touched.
private final class FakeDock: DockPreferences {
    var entries: [DockEntry]?
    var writes = 0
    var restarts = 0

    init(_ entries: [DockEntry]?) { self.entries = entries }
    func read() -> [DockEntry]? { entries }
    func write(_ new: [DockEntry]) throws {
        entries = new
        writes += 1
    }
    func restart() { restarts += 1 }

    var names: [String] {
        (entries ?? []).map {
            DockEditor.url(of: $0)?.deletingPathExtension().lastPathComponent ?? "-"
        }
    }
}

private func app(_ name: String) -> URL { URL(filePath: "/Applications/\(name).app") }

/// A tile as the real Dock stores it: trailing slash, percent encoding, extra keys.
private func tile(_ name: String) -> DockEntry {
    let encoded = name.replacingOccurrences(of: " ", with: "%20")
    return [
        "GUID": 42,
        "tile-type": "file-tile",
        "tile-data": [
            "file-data": [
                "_CFURLString": "file:///Applications/\(encoded).app/", "_CFURLStringType": 15,
            ],
            "file-label": name,
            "file-type": 41,
            "book": Data([1, 2, 3]),
        ] as [String: Any],
    ]
}

private func backupsDirectory() -> URL {
    URL.temporaryDirectory.appending(path: "nest-dock-\(UUID().uuidString)")
}

private func equal(_ a: [DockEntry]?, _ b: [DockEntry]?) -> Bool {
    (a ?? []) as NSArray == (b ?? []) as NSArray
}

@Test func mergeReplacesTargetAndRemovesDragged() throws {
    let dock = FakeDock([tile("A"), tile("B"), tile("C")])
    let editor = DockEditor(prefs: dock, backups: backupsDirectory())
    try editor.apply(removing: [app("A"), app("B")], inserting: [app("S")], at: app("B"))
    #expect(dock.names == ["S", "C"])
    // Again after the restart, in case the Dock saved its own list in between.
    #expect(dock.writes == 2)
    #expect(dock.restarts == 1)
}

@Test func unpinnedAnchorAppends() throws {
    let dock = FakeDock([tile("A"), tile("B")])
    let editor = DockEditor(prefs: dock, backups: backupsDirectory())
    try editor.apply(removing: [], inserting: [app("S")], at: app("Nope"))
    try editor.apply(removing: [], inserting: [app("T")], at: nil)
    #expect(dock.names == ["A", "B", "S", "T"])
}

@Test func matchesEncodedDockURLsAndNeverDuplicates() throws {
    let dock = FakeDock([tile("A B"), tile("C")])
    let editor = DockEditor(prefs: dock, backups: backupsDirectory())
    try editor.apply(removing: [], inserting: [app("A B")], at: app("C"))
    #expect(dock.writes == 0)
    #expect(dock.restarts == 0)
    try editor.apply(removing: [], inserting: [app("D"), app("C"), app("D")], at: nil)
    #expect(dock.names == ["A B", "C", "D"])
    try editor.apply(removing: [app("A B")], inserting: [], at: nil)
    #expect(dock.names == ["C", "D"])
}

@Test func untouchedEntriesKeepAllKeys() throws {
    let spacer: DockEntry = ["tile-type": "spacer-tile", "tile-data": [String: Any]()]
    let dock = FakeDock([tile("A"), spacer, tile("C")])
    let editor = DockEditor(prefs: dock, backups: backupsDirectory())
    try editor.apply(removing: [app("C")], inserting: [app("S")], at: app("C"))
    #expect(equal(Array(dock.entries!.prefix(2)), [tile("A"), spacer]))
    #expect(dock.names == ["A", "-", "S"])
}

@Test func newEntryHasDockShape() throws {
    let entry = DockEditor.entry(for: app("A B"))
    let data = try #require(entry["tile-data"] as? [String: Any])
    let file = try #require(data["file-data"] as? [String: Any])
    #expect(entry["tile-type"] as? String == "file-tile")
    #expect(entry["GUID"] is Int)
    #expect(file["_CFURLString"] as? String == "file:///Applications/A%20B.app/")
    #expect(file["_CFURLStringType"] as? Int == 15)
    #expect(data["file-label"] as? String == "A B")
    #expect(data["file-type"] as? Int == 41)
    #expect(DockEditor.url(of: entry)?.standardizedFileURL.path == "/Applications/A B.app")
}

@Test func unreadableThrowsAndWritesNothing() {
    let dock = FakeDock(nil)
    let backups = backupsDirectory()
    let editor = DockEditor(prefs: dock, backups: backups)
    #expect(throws: DockError.unreadable) {
        try editor.apply(removing: [], inserting: [app("S")], at: nil)
    }
    #expect(dock.writes == 0)
    #expect(dock.restarts == 0)
    #expect(!FileManager.default.fileExists(atPath: backups.path))
}

@Test func emptyResultThrows() {
    let dock = FakeDock([tile("A")])
    let editor = DockEditor(prefs: dock, backups: backupsDirectory())
    #expect(throws: DockError.wouldEmpty) {
        try editor.apply(removing: [app("A")], inserting: [], at: nil)
    }
    #expect(dock.writes == 0)
}

@Test func failedBackupBlocksWrite() throws {
    let file = backupsDirectory()
    try Data().write(to: file)  // a file where the directory should be
    let dock = FakeDock([tile("A")])
    let editor = DockEditor(prefs: dock, backups: file)
    #expect(throws: (any Error).self) {
        try editor.apply(removing: [], inserting: [app("S")], at: nil)
    }
    #expect(dock.writes == 0)
    #expect(dock.restarts == 0)
}

@Test func originalBackupNeverOverwritten() throws {
    let backups = backupsDirectory()
    let dock = FakeDock([tile("A")])
    let editor = DockEditor(prefs: dock, backups: backups)
    try editor.apply(removing: [], inserting: [app("S0")], at: nil)
    let original = try Data(contentsOf: backups.appending(path: "original.plist"))
    for i in 1...25 {
        try editor.apply(removing: [], inserting: [app("S\(i)")], at: nil)
    }
    #expect(try Data(contentsOf: backups.appending(path: "original.plist")) == original)
    let copies = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        .filter { $0 != "original.plist" }.sorted()
    #expect(copies.count == 20)
    // The newest copy is the Dock as it was before the last write.
    let newest = try Data(contentsOf: backups.appending(path: copies.last!))
    let list = try PropertyListSerialization.propertyList(from: newest, format: nil)
    #expect((list as? [Any])?.count == 26)
}

@Test func restoreOriginalReturnsFirstList() throws {
    let first = [tile("A"), tile("B")]
    let dock = FakeDock(first)
    let editor = DockEditor(prefs: dock, backups: backupsDirectory())
    #expect(throws: DockError.noBackup) { try editor.restoreOriginal() }
    #expect(dock.writes == 0)
    try editor.apply(removing: [app("A")], inserting: [app("S")], at: app("A"))
    try editor.apply(removing: [], inserting: [app("T")], at: nil)
    try editor.restoreOriginal()
    #expect(equal(dock.entries, first))
    #expect(dock.restarts == 3)
}

@Test func heldEditsAreAppliedTogether() throws {
    let dock = FakeDock([tile("A"), tile("B"), tile("C")])
    let editor = DockEditor(prefs: dock, backups: backupsDirectory())
    editor.hold()
    try editor.apply(removing: [app("A"), app("B")], inserting: [app("S")], at: app("B"))
    try editor.apply(removing: [app("S")], inserting: [app("T")], at: app("S"))
    #expect(dock.restarts == 0 && dock.names == ["A", "B", "C"])
    #expect(editor.entries?.count == 2)
    // The user moves things around in the meantime.
    dock.entries = [tile("C"), tile("D"), tile("B"), tile("A")]
    try editor.release()
    #expect(dock.names == ["C", "D", "T"])
    #expect(dock.restarts == 1 && !editor.hasHeldEdits)
    try editor.release()
    #expect(dock.restarts == 1)
}

@Test func replacingAnAppWithItselfRenewsItsEntry() throws {
    let dock = FakeDock([tile("A"), tile("B")])
    let editor = DockEditor(prefs: dock, backups: backupsDirectory())
    try editor.apply(removing: [app("A")], inserting: [app("A")], at: app("A"))
    #expect(dock.names == ["A", "B"])
    #expect(dock.entries?.first?["GUID"] as? Int != 42)
}

/// Merged into a folder and dragged out again before the Dock learned of either.
@Test func placedAppSurvivesEarlierHeldEdits() throws {
    for byDock in [true, false] {
        let dock = FakeDock([tile("A"), tile("B"), tile("C")])
        let editor = DockEditor(prefs: dock, backups: backupsDirectory())
        editor.hold()
        try editor.apply(removing: [app("A"), app("B")], inserting: [app("S")], at: app("B"))
        try editor.place(app("A"), before: app("C"), byDock: byDock)
        // The Dock lists what it took by itself, but not what was dropped on an icon.
        if byDock { dock.entries = [tile("B"), tile("C"), tile("A")] }
        try editor.release()
        #expect(dock.names == (byDock ? ["S", "C", "A"] : ["S", "A", "C"]))
    }
}
