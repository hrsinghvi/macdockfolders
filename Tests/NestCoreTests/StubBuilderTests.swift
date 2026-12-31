import AppKit
import Testing

@testable import NestCore

/// Builds into a temporary directory that is removed afterwards. `/usr/bin/true` stands in for the
/// stub, so nothing here is ever launched.
@MainActor private final class Sandbox {
    let directory = FileManager.default.temporaryDirectory.appending(path: "nest-\(UUID())")
    lazy var builder = StubBuilder(
        directory: directory, stubBinary: URL(filePath: "/usr/bin/true"))

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func contents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }
}

private func folder(_ name: String, id: UUID = UUID()) -> Folder {
    let paths = ["/System/Applications/Calculator.app", "/System/Applications/Notes.app"]
    return Folder(id: id, name: name, apps: paths.compactMap { AppRef(url: URL(filePath: $0)) })
}

private func info(_ app: URL) throws -> NSDictionary {
    try NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"), error: ())
}

@MainActor @Test func buildsBundleWithFolderID() throws {
    let sandbox = try Sandbox()
    let work = folder("Work")
    let app = try sandbox.builder.build(work)
    #expect(app.lastPathComponent == "Work.app")
    let info = try info(app)
    #expect(info["NestFolderID"] as? String == work.id.uuidString)
    #expect(info["LSUIElement"] as? Bool == true)
    // Where macOS keeps an app's custom icon.
    #expect(FileManager.default.fileExists(atPath: app.path + "/Icon\r"))
}

@MainActor @Test func signatureVerifies() throws {
    let sandbox = try Sandbox()
    let app = try sandbox.builder.build(folder("Work"))
    let codesign = try Process.run(
        URL(filePath: "/usr/bin/codesign"), arguments: ["--verify", app.path])
    codesign.waitUntilExit()
    #expect(codesign.terminationStatus == 0)
}

@MainActor @Test func renameRemovesOldBundle() throws {
    let sandbox = try Sandbox()
    let id = UUID()
    try sandbox.builder.build(folder("Work", id: id))
    try sandbox.builder.build(folder("Other"))
    try sandbox.builder.build(folder("Play", id: id))
    #expect(try sandbox.contents() == ["Other.app", "Play.app"])
    try sandbox.builder.build(folder("play", id: id))
    #expect(try sandbox.contents() == ["Other.app", "play.app"])
}

@MainActor
@Test(arguments: [("a/b:c", "a-b-c.app"), ("../../x", "-..-x.app"), ("..", "Folder.app")])
func unsafeNameBuildsOneBundle(name: String, expected: String) throws {
    let sandbox = try Sandbox()
    try sandbox.builder.build(folder(name))
    #expect(try sandbox.contents() == [expected])
}

@MainActor @Test func neverOverwritesAnotherApp() throws {
    let sandbox = try Sandbox()
    let id = UUID()
    try sandbox.builder.build(folder("Work", id: id))
    let foreign = sandbox.directory.appending(path: "Mine.app/keep")
    try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
    let other = folder("Other")
    let otherApp = try sandbox.builder.build(other)

    #expect(throws: CocoaError.self) { try sandbox.builder.build(folder("Mine", id: id)) }
    #expect(throws: CocoaError.self) { try sandbox.builder.build(folder("Other", id: id)) }
    #expect(try sandbox.contents() == ["Mine.app", "Other.app", "Work.app"])
    #expect(FileManager.default.fileExists(atPath: foreign.path))
    #expect(try info(otherApp)["NestFolderID"] as? String == other.id.uuidString)
}

@MainActor @Test func failedBuildKeepsOldBundle() throws {
    let sandbox = try Sandbox()
    let work = folder("Work")
    let app = try sandbox.builder.build(work)
    let broken = StubBuilder(directory: sandbox.directory, stubBinary: URL(filePath: "/nope"))
    #expect(throws: (any Error).self) { try broken.build(work) }
    #expect(try info(app)["NestFolderID"] as? String == work.id.uuidString)
}

@MainActor @Test func deleteRemovesOnlyThatFolder() throws {
    let sandbox = try Sandbox()
    let work = folder("Work")
    try sandbox.builder.build(work)
    try sandbox.builder.build(folder("Other"))
    try sandbox.builder.delete(work.id)
    try sandbox.builder.delete(UUID())
    #expect(try sandbox.contents() == ["Other.app"])
}

@MainActor @Test func iconHasRequestedSize() throws {
    let apps = [URL(filePath: "/System/Applications/Calculator.app")]
    let image = FolderIcon.render(apps: apps, size: 128)
    #expect(image.size == NSSize(width: 128, height: 128))
    let bitmap = try #require(image.representations.first as? NSBitmapImageRep)
    #expect(bitmap.pixelsWide == 128 && bitmap.pixelsHigh == 128)
    // Between the mini icons there is only glass, and the Dock shows through it.
    let glass = try #require(bitmap.colorAt(x: 64, y: 64)?.alphaComponent)
    #expect(glass > 0 && glass < 0.6)
}

@MainActor @Test func appOfAnOlderNestIsOutdated() throws {
    let sandbox = try Sandbox()
    let work = folder("Work")
    let app = try sandbox.builder.build(work)
    #expect(!sandbox.builder.isOutdated(work.id))
    let info = NSMutableDictionary(dictionary: try info(app))
    info["CFBundleVersion"] = "1"
    try info.write(to: app.appending(path: "Contents/Info.plist"))
    #expect(sandbox.builder.isOutdated(work.id))
}
