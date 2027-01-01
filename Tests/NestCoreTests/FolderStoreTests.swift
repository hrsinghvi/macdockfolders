import Foundation
import Testing

@testable import NestCore

/// Temporary directory holding fake `.app` bundles and the store file.
private struct Sandbox {
    let root = URL.temporaryDirectory.appending(path: "nest-store-\(UUID().uuidString)")

    func app(_ name: String) throws -> AppRef {
        let url = root.appending(path: "\(name).app")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return try #require(AppRef(url: url))
    }

    func store() throws -> FolderStore { try FolderStore(directory: root) }
}

@Test func roundTripsThroughDisk() throws {
    let box = Sandbox()
    let (a, b, c) = (try box.app("A"), try box.app("B"), try box.app("C"))
    let store = try box.store()
    let folder = try store.create(name: "Work", apps: [a, b])
    try store.add(c, to: folder.id)
    try store.move(in: folder.id, from: 2, to: 0)
    try store.rename(folder.id, to: "Play")

    let loaded = try box.store().folders
    #expect(loaded == store.folders)
    #expect(loaded == [Folder(id: folder.id, name: "Play", apps: [c, a, b])])
}

@Test func addingSameAppTwiceKeepsOne() throws {
    let box = Sandbox()
    let (a, b) = (try box.app("A"), try box.app("B"))
    let store = try box.store()
    let folder = try store.create(name: "Work", apps: [a, a])
    try store.add(b, to: folder.id)
    try store.add(b, to: folder.id)
    #expect(store.folders.first?.apps == [a, b])
}

@Test func removingKeepsFolderWhileTwoRemain() throws {
    let box = Sandbox()
    let (a, b, c) = (try box.app("A"), try box.app("B"), try box.app("C"))
    let store = try box.store()
    let folder = try store.create(name: "Work", apps: [a, b, c])
    #expect(try store.remove(b, from: folder.id) == [b])
    #expect(try store.remove(b, from: folder.id) == [])
    #expect(try box.store().folders.first?.apps == [a, c])
}

@Test func removingToOneAppDissolves() throws {
    let box = Sandbox()
    let (a, b) = (try box.app("A"), try box.app("B"))
    let store = try box.store()
    let folder = try store.create(name: "Work", apps: [a, b])
    #expect(try store.remove(a, from: folder.id) == [a, b])
    #expect(store.folders.isEmpty)
    #expect(try box.store().folders.isEmpty)
}

@Test func unknownFolderAndBadIndexThrow() throws {
    let box = Sandbox()
    let a = try box.app("A")
    let store = try box.store()
    let missing = UUID()
    #expect(throws: FolderStoreError.unknownFolder(missing)) { try store.add(a, to: missing) }
    #expect(throws: FolderStoreError.unknownFolder(missing)) {
        try store.remove(a, from: missing)
    }
    #expect(throws: FolderStoreError.unknownFolder(missing)) {
        try store.move(in: missing, from: 0, to: 0)
    }
    #expect(throws: FolderStoreError.unknownFolder(missing)) {
        try store.rename(missing, to: "x")
    }
    let folder = try store.create(name: "Work", apps: [a])
    #expect(throws: FolderStoreError.badIndex) { try store.move(in: folder.id, from: 0, to: 1) }
    #expect(throws: FolderStoreError.badIndex) { try store.move(in: folder.id, from: -1, to: 0) }
}

@Test func sanitizes() {
    #expect(FolderStore.sanitized("a/b:c", existing: []) == "a-b-c")
    #expect(FolderStore.sanitized("  ", existing: []) == "Folder")
    #expect(FolderStore.sanitized(".x", existing: []) == "x")
    #expect(FolderStore.sanitized(" . .x\u{0}\n", existing: []) == "x")
    #expect(FolderStore.sanitized("Work", existing: ["Work"]) == "Work 2")
    #expect(FolderStore.sanitized("work", existing: ["Work", "WORK 2"]) == "work 3")
    #expect(
        FolderStore.sanitized(String(repeating: "é", count: 500), existing: []).utf8.count <= 200)
}

@Test func createAndRenameKeepNamesUnique() throws {
    let box = Sandbox()
    let a = try box.app("A")
    let store = try box.store()
    let first = try store.create(name: "Work", apps: [a])
    #expect(try store.create(name: "Work", apps: [a]).name == "Work 2")
    try store.rename(first.id, to: "Work")
    #expect(store.folders.first?.name == "Work")
}

@Test func missingAppResolvesNil() throws {
    let box = Sandbox()
    var app = try box.app("Gone")
    app.bundleID = "dev.nest.tests.does-not-exist"
    try FileManager.default.removeItem(atPath: app.path)
    #expect(app.resolvedURL() == nil)
}

@Test func corruptStoreFileThrowsAndIsNotOverwritten() throws {
    let box = Sandbox()
    try FileManager.default.createDirectory(at: box.root, withIntermediateDirectories: true)
    let file = box.root.appending(path: "folders.json")
    try Data("not json".utf8).write(to: file)
    #expect(throws: DecodingError.self) { try box.store() }
    #expect(try Data(contentsOf: file) == Data("not json".utf8))
}

@Test func foldersFromBeforeStylesAndBrokenStylesStillLoad() throws {
    let directory = URL.temporaryDirectory.appending(path: "nest-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let (old, odd) = (UUID(), UUID())
    try Data(
        """
        [{"id":"\(old)","name":"Old","apps":[]},
         {"id":"\(odd)","name":"Odd","apps":[],
          "style":{"grid":99,"strength":-3,"icon":"nonsense","showsNames":false}}]
        """.utf8
    ).write(to: directory.appending(path: "folders.json"))
    let store = try FolderStore(directory: directory)
    #expect(store.folders[0].style == FolderStyle())
    #expect(store.folders[1].style.grid == 4 && store.folders[1].style.strength == 0)
    #expect(store.folders[1].style.icon == .apps && !store.folders[1].style.showsNames)
    var style = FolderStyle()
    style.tint = Tint.presets[0].tint
    style.icon = .emoji("🎧")
    style.shortcut = Shortcut(keyCode: 40, modifiers: 256, key: "K")
    try store.setStyle(style, of: old)
    #expect(try FolderStore(directory: directory).folders[0].style == style)
}

@Test func joinedEmojiStayWhole() {
    #expect(FolderStore.sanitized("👨‍👩‍👧 A\u{7}", existing: []) == "👨‍👩‍👧 A")
}

@Test func movedAppIsTheSameApp() throws {
    var old = try #require(AppRef(url: URL(filePath: "/System/Applications/Mail.app")))
    let now = old
    old.path = "/Applications/Mail.app"
    #expect(old.isSame(as: now))
    let other = try #require(AppRef(url: URL(filePath: "/System/Applications/Notes.app")))
    #expect(!old.isSame(as: other))
}
