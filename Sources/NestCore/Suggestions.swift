import Foundation

/// Folders worth making, grouped by the category each app gives itself. All read on this Mac.
public enum Suggestions {
    public struct Group: Identifiable, Hashable, Sendable {
        public let name: String
        public let apps: [URL]
        public var id: String { name }
    }

    private static let groups: [(name: String, categories: [String])] = [
        ("Work", ["productivity", "business", "finance"]),
        ("Social", ["social-networking"]),
        ("Music & Video", ["music", "video", "entertainment"]),
        ("Creative", ["graphics-design", "photography"]),
        ("Developer", ["developer-tools"]),
        ("Games", ["games"]),
        ("Reading & Learning", ["books", "education", "magazines", "news", "reference"]),
        (
            "Life",
            [
                "food-drink", "healthcare-fitness", "lifestyle", "medical", "navigation",
                "shopping", "sports", "travel", "weather",
            ]
        ),
        ("Utilities", ["utilities"]),
    ]

    /// Popular apps that name no category.
    private static let known = [
        "com.apple.calculator": "utilities",
        "com.apple.clock": "utilities",
        "com.apple.DiskUtility": "utilities",
        "com.apple.findmy": "utilities",
        "com.apple.Magnifier": "utilities",
        "com.apple.Passwords": "utilities",
        "com.apple.ScreenContinuity": "utilities",
        "com.apple.mobilephone": "social-networking",
        "com.apple.podcasts": "entertainment",
        "com.apple.stocks": "finance",
        "com.apple.weather": "weather",
        "com.apple.Home": "lifestyle",
        // Browsers, beside Safari, which says it is for productivity.
        "com.brave.Browser": "productivity",
        "com.google.Chrome": "productivity",
        "com.microsoft.edgemac": "productivity",
        "company.thebrowser.Browser": "productivity",
        "company.thebrowser.dia": "productivity",
        "org.mozilla.firefox": "productivity",
        "com.google.drivefs": "productivity",
        "com.google.drivefs.shortcuts.docs": "productivity",
        "com.google.drivefs.shortcuts.sheets": "productivity",
        "com.google.drivefs.shortcuts.slides": "productivity",
        "com.roblox.RobloxPlayer": "games",
        "com.valvesoftware.steam": "games",
    ]

    /// `LSApplicationCategoryType`, or what the table says for an app without one.
    public static func category(of app: URL) -> String? {
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        if let own = info?["LSApplicationCategoryType"] as? String, !own.isEmpty { return own }
        let id = info?["CFBundleIdentifier"] as? String
        return id.flatMap { known[$0] }.map { "public.app-category.\($0)" }
    }

    /// Groups of two or more, each app in at most one. Apps keep the order they are given in.
    public static func groups(for apps: [(url: URL, category: String?)]) -> [Group] {
        var members: [String: [URL]] = [:]
        var seen: Set<URL> = []
        for app in apps where seen.insert(app.url).inserted {
            guard var category = app.category?.split(separator: ".").last.map(String.init) else {
                continue
            }
            // Games have kinds: "action-games" and so on.
            if category.hasSuffix("-games") { category = "games" }
            guard let group = groups.first(where: { $0.categories.contains(category) }) else {
                continue
            }
            members[group.name, default: []].append(app.url)
        }
        return groups.compactMap { group in
            guard let apps = members[group.name], apps.count > 1 else { return nil }
            return Group(name: group.name, apps: apps)
        }
    }
}
