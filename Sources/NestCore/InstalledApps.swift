import Foundation

/// Apps the user can put in a folder.
public enum InstalledApps {
    public static let directories = [
        URL(filePath: "/Applications"), URL(filePath: "/System/Applications"),
        // Safari web apps live here.
        URL.homeDirectory.appending(path: "Applications"),
    ]

    /// The apps in `directories` and their subfolders (one level, such as Utilities), sorted by
    /// name as Finder does. Leaves out Nest, Finder and the folder apps.
    public static func all(
        in directories: [URL] = directories, excluding folderApps: URL = NestPaths.folderApps
    ) -> [URL] {
        let skipped = folderApps.resolvingSymlinksInPath().path
        var seen: Set<String> = []
        var apps: [(url: URL, name: String)] = []

        func scan(_ directory: URL, deeper: Bool) {
            // By path: the listing by URL would follow a linked directory elsewhere.
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for file in names where !file.hasPrefix(".") {
                let url = directory.appending(path: file)
                if url.pathExtension != "app" {
                    if deeper, url.resolvingSymlinksInPath().path != skipped {
                        scan(url, deeper: false)
                    }
                    continue
                }
                guard seen.insert(url.resolvingSymlinksInPath().path).inserted else { continue }
                let info = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))
                let id = info?["CFBundleIdentifier"] as? String
                guard id != "com.apple.finder", id != NestPaths.bundleID else { continue }
                var name = FileManager.default.displayName(atPath: url.path)
                if name.hasSuffix(".app") { name.removeLast(4) }
                apps.append((url, name))
            }
        }

        for directory in directories { scan(directory, deeper: true) }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map(\.url)
    }
}
