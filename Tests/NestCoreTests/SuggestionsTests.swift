import Foundation
import NestCore
import Testing

@testable import Nest

private func url(_ name: String) -> URL { URL(filePath: "/Applications/\(name).app") }

private func app(_ name: String, _ category: String?) -> (url: URL, category: String?) {
    (url(name), category.map { "public.app-category.\($0)" })
}

@Test func groupsRelatedCategoriesInAFixedOrder() {
    let groups = Suggestions.groups(for: [
        app("Chess", "board-games"), app("Music", "music"), app("Mail", "productivity"),
        app("TV", "video"), app("Xcode", "developer-tools"), app("Slack", "business"),
        app("Roblox", "games"), app("Unknown", nil), app("Odd", "no-such-thing"),
        app("Messages", "social-networking"), app("Mail", "productivity"),
    ])
    #expect(groups.map(\.name) == ["Work", "Music & Video", "Games"])
    #expect(
        groups.map(\.apps)
            == [["Mail", "Slack"], ["Music", "TV"], ["Chess", "Roblox"]].map {
                $0.map(url)
            })
}

@Test func nothingToSuggestForLoneApps() {
    #expect(Suggestions.groups(for: [app("Mail", "productivity")]).isEmpty)
    #expect(Suggestions.groups(for: []).isEmpty)
}

@Test func categoryComesFromInfoPlistOrTheTable() throws {
    let root = URL.temporaryDirectory.appending(path: "nest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    func bundle(_ name: String, _ info: [String: Any]) throws -> URL {
        let contents = root.appending(path: "\(name).app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try (info as NSDictionary).write(to: contents.appending(path: "Info.plist"))
        return root.appending(path: "\(name).app")
    }
    let own = try bundle(
        "A",
        [
            "CFBundleIdentifier": "com.google.Chrome",
            "LSApplicationCategoryType": "public.app-category.games",
        ])
    let known = try bundle("B", ["CFBundleIdentifier": "com.google.Chrome"])
    let empty = try bundle("C", ["LSApplicationCategoryType": ""])
    #expect(Suggestions.category(of: own) == "public.app-category.games")
    #expect(Suggestions.category(of: known) == "public.app-category.productivity")
    #expect(Suggestions.category(of: empty) == nil)
}

private final class PinnedDock: DockPreferences {
    var entries: [DockEntry]?
    init(_ urls: [URL]) { entries = urls.map(DockEditor.entry(for:)) }
    func read() -> [DockEntry]? { entries }
    func write(_ entries: [DockEntry]) throws { self.entries = entries }
    func restart() {}
}

@MainActor @Test func offersPinnedAppsThatAreInNoFolder() throws {
    let root = URL.temporaryDirectory.appending(path: "nest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    func system(_ name: String) -> URL { URL(filePath: "/System/Applications/\(name).app") }
    let dock = PinnedDock(["Mail", "Notes", "Calendar", "Music"].map(system))
    let nest = try Coordinator(
        support: root.appending(path: "support"), folderApps: root.appending(path: "apps"),
        stubBinary: URL(filePath: "/usr/bin/true"), prefs: dock)
    try nest.makeFolder(name: "Media", apps: [system("Notes"), system("Music")])
    let names = SuggestionsView.candidates(prefs: dock, coordinator: nest)
        .map { $0.deletingPathExtension().lastPathComponent }
    // Neither the folder's own app nor the apps inside it.
    #expect(names == ["Mail", "Calendar"])
}
