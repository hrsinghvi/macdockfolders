import Foundation

/// One tile of the Dock's `persistent-apps` list.
public typealias DockEntry = [String: Any]

/// A protocol only so tests never touch the real Dock.
public protocol DockPreferences {
    func read() -> [DockEntry]?
    func write(_ entries: [DockEntry]) throws
    func restart()
}

public struct SystemDockPreferences: DockPreferences {
    private static var key: CFString { "persistent-apps" as CFString }
    private static var domain: CFString { "com.apple.dock" as CFString }

    public init() {}

    public func read() -> [DockEntry]? {
        CFPreferencesAppSynchronize(Self.domain)
        return CFPreferencesCopyAppValue(Self.key, Self.domain) as? [DockEntry]
    }

    public func write(_ entries: [DockEntry]) throws {
        CFPreferencesSetAppValue(Self.key, entries as CFArray, Self.domain)
        guard CFPreferencesAppSynchronize(Self.domain) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Killed, not asked to quit: a quitting Dock first saves the list it has in memory, which
    /// would throw away a change made within a few seconds of the previous one.
    public func restart() {
        let killall = Process()
        killall.executableURL = URL(filePath: "/usr/bin/killall")
        killall.arguments = ["-KILL", "Dock"]
        guard (try? killall.run()) != nil else { return }
        killall.waitUntilExit()
    }
}

public enum DockError: Error { case unreadable, wouldEmpty, noBackup }

public struct DockEditor {
    private let prefs: DockPreferences
    private let backups: URL

    public init(prefs: DockPreferences, backups: URL) {
        self.prefs = prefs
        self.backups = backups
    }

    /// Inserts at `anchor`'s position, or at the end if it is not pinned.
    /// Does nothing (no write, no restart) if there is nothing to change.
    public func apply(removing: [URL], inserting: [URL], at anchor: URL?) throws {
        guard let current = prefs.read() else { throw DockError.unreadable }
        var index = anchor.flatMap { anchor in
            current.firstIndex { Self.path(of: $0) == Self.path(anchor) }
        }
        let doomed = Set(removing.map(Self.path))
        if let i = index {
            index = i - current[..<i].count { Self.path(of: $0).map(doomed.contains) ?? false }
        }
        var entries = current.filter { !(Self.path(of: $0).map(doomed.contains) ?? false) }

        var pinned = Set(entries.compactMap(Self.path(of:)))
        let new = inserting.filter { pinned.insert(Self.path($0)).inserted }
        if new.isEmpty && entries.count == current.count { return }

        entries.insert(contentsOf: new.map(Self.entry(for:)), at: index ?? entries.endIndex)
        try replace(current, with: entries)
    }

    /// Puts back the list as it was before Nest's first change.
    public func restoreOriginal() throws {
        guard let data = try? Data(contentsOf: original),
            let entries = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [DockEntry]
        else { throw DockError.noBackup }
        guard let current = prefs.read() else { throw DockError.unreadable }
        try replace(current, with: entries)
    }

    public static func url(of entry: DockEntry) -> URL? {
        guard let tile = entry["tile-data"] as? [String: Any],
            let file = tile["file-data"] as? [String: Any],
            let string = file["_CFURLString"] as? String
        else { return nil }
        return string.hasPrefix("/") ? URL(filePath: string) : URL(string: string)
    }

    public static func entry(for url: URL) -> DockEntry {
        var tile: [String: Any] = [
            "file-data": [
                "_CFURLString": URL(filePath: path(url), directoryHint: .isDirectory)
                    .absoluteString,
                "_CFURLStringType": 15,
            ] as [String: Any],
            "file-label": url.deletingPathExtension().lastPathComponent,
            "file-type": 41,
        ]
        // Read from disk: `Bundle` remembers a path, and a new folder can reuse an old one's name.
        let info = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))
        tile["bundle-identifier"] = info?["CFBundleIdentifier"] as? String
        return [
            "GUID": Int.random(in: 1...Int(UInt32.max)),
            "tile-type": "file-tile",
            "tile-data": tile,
        ]
    }

    private static func path(_ url: URL) -> String { url.standardizedFileURL.path }

    private static func path(of entry: DockEntry) -> String? { url(of: entry).map(path) }

    private var original: URL { backups.appending(path: "original.plist") }

    /// The only way the Dock is written: never empty, and only after a backup.
    private func replace(_ current: [DockEntry], with entries: [DockEntry]) throws {
        guard !entries.isEmpty else { throw DockError.wouldEmpty }
        try backUp(current)
        try prefs.write(entries)
        prefs.restart()
        // The Dock may have saved its own list just before it was stopped. It reads ours again
        // while it starts.
        try prefs.write(entries)
    }

    private func backUp(_ entries: [DockEntry]) throws {
        let files = FileManager.default
        try files.createDirectory(at: backups, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: entries, format: .xml, options: 0)
        if !files.fileExists(atPath: original.path) {
            try data.write(to: original, options: .atomic)
        }
        // Fixed width, so names sort by age.
        let name = String(format: "dock-%017.6f.plist", Date().timeIntervalSince1970)
        try data.write(to: backups.appending(path: name), options: .atomic)

        // A failed cleanup is no reason to block the change.
        let copies = ((try? files.contentsOfDirectory(atPath: backups.path)) ?? [])
            .filter { $0.hasPrefix("dock-") }
            .sorted()
        for old in copies.dropLast(20) {
            try? files.removeItem(at: backups.appending(path: old))
        }
    }
}
