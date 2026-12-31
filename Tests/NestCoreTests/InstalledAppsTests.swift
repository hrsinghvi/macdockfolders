import Foundation
import NestCore
import Testing

private func bundle(_ url: URL, id: String? = nil) throws {
    let contents = url.appending(path: "Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let info: [String: Any] = id.map { ["CFBundleIdentifier": $0] } ?? [:]
    try (info as NSDictionary).write(to: contents.appending(path: "Info.plist"))
}

@Test func listsAppsByNameOneFolderDeep() throws {
    let files = FileManager.default
    let root = URL.temporaryDirectory.appending(path: "nest-\(UUID().uuidString)")
    defer { try? files.removeItem(at: root) }
    let apps = root.appending(path: "Applications")
    let user = root.appending(path: "User")
    let own = user.appending(path: "Nest")

    try bundle(apps.appending(path: "Zed.app"))
    try bundle(apps.appending(path: "App 10.app"))
    try bundle(apps.appending(path: "App 2.app"))
    try bundle(apps.appending(path: "Utilities/terminal.app"))
    try bundle(apps.appending(path: "Zed.app/Contents/Helper.app"))
    try bundle(apps.appending(path: "Suite/Too/Deep.app"))
    try bundle(apps.appending(path: "Finder.app"), id: "com.apple.finder")
    try bundle(apps.appending(path: "Nest.app"), id: NestPaths.bundleID)
    try bundle(own.appending(path: "Folder.app"))
    try bundle(user.appending(path: "Web App.app"))
    // Safari is a link to an app elsewhere.
    try bundle(root.appending(path: "Cryptex/Safari.app"))
    try files.createSymbolicLink(
        at: apps.appending(path: "Safari.app"),
        withDestinationURL: root.appending(path: "Cryptex/Safari.app"))
    try files.createSymbolicLink(
        at: user.appending(path: "Zed.app"), withDestinationURL: apps.appending(path: "Zed.app"))

    let found = InstalledApps.all(
        in: [apps, user, apps, root.appending(path: "Missing")], excluding: own)
    #expect(
        found.map { $0.deletingPathExtension().lastPathComponent }
            == ["App 2", "App 10", "Safari", "terminal", "Web App", "Zed"])
    #expect(found.first { $0.lastPathComponent == "Safari.app" }?.path.contains("Cryptex") == false)
}

@Test func findsThisMacsAppsQuickly() {
    let clock = ContinuousClock()
    var found: [URL] = []
    _ = InstalledApps.all()
    let time = clock.measure { found = InstalledApps.all() }
    #expect(found.contains { $0.lastPathComponent == "Safari.app" })
    #expect(found.contains { $0.lastPathComponent == "Terminal.app" })
    // Far above the 100 ms aimed for, so a busy machine doesn't fail the build.
    #expect(time < .seconds(1))
    print("InstalledApps.all: \(found.count) apps in \(time)")
}
