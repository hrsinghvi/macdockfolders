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

public enum DockError: LocalizedError {
    case unreadable, wouldEmpty, noBackup

    public var errorDescription: String? {
        switch self {
        case .unreadable: "Nest can't read the Dock's list of apps."
        case .wouldEmpty:
            "Nest never leaves the Dock without apps. Put another app in the Dock first."
        case .noBackup: "There is no backup of the Dock."
        }
    }
}

public final class DockEditor {
    private struct Edit: Codable {
        var removing: [URL]
        var inserting: [URL]
        let anchor: URL?
    }

    private let prefs: DockPreferences
    private let backups: URL
    /// Edits waiting for `release()`. Nil while every edit is applied at once. Also on disk, so
    /// that they are not lost when Nest ends first.
    private var held: [Edit]? { didSet { savePending() } }

    public init(prefs: DockPreferences, backups: URL) {
        self.prefs = prefs
        self.backups = backups
        if let data = try? Data(contentsOf: pending) {
            held = try? JSONDecoder().decode([Edit].self, from: data)
        }
    }

    /// The Dock's list as it will be once held edits are applied.
    public var entries: [DockEntry]? {
        prefs.read().map { (held ?? []).reduce($0) { Self.apply($1, to: $0) } }
    }

    public var hasHeldEdits: Bool { held?.isEmpty == false }

    /// Collects edits from now on, so the Dock restarts once instead of after each of them.
    public func hold() { held = held ?? [] }

    /// Applies what was held to the Dock's list as it is now, so changes made in the Dock
    /// meanwhile survive. When that fails they stay held, to try again.
    public func release() throws {
        let edits = held ?? []
        if !edits.isEmpty {
            guard let current = prefs.read() else { throw DockError.unreadable }
            let entries = edits.reduce(current) { Self.apply($1, to: $0) }
            if !(entries as NSArray).isEqual(to: current) {
                try replace(current, with: entries)
            }
        }
        // Restarting the Dock runs the run loop, so there may be new ones.
        let new = Array((held ?? []).dropFirst(edits.count))
        held = new.isEmpty ? nil : new
    }

    /// Drops the edits `work` held when it fails, or when they would empty the Dock.
    public func allOrNothing<Result>(_ work: () throws -> Result) throws -> Result {
        let before = held
        do {
            let result = try work()
            if hasHeldEdits, entries?.isEmpty == true, prefs.read()?.isEmpty == false {
                throw DockError.wouldEmpty
            }
            return result
        } catch {
            held = before
            throw error
        }
    }

    private var pending: URL { backups.appending(path: "pending.json") }

    private func savePending() {
        if let held, !held.isEmpty {
            try? FileManager.default.createDirectory(
                at: backups, withIntermediateDirectories: true)
            try? JSONEncoder().encode(held).write(to: pending, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: pending)
        }
    }

    /// Inserts at `anchor`'s position, or at the end if it is not pinned. An app that is removed
    /// and inserted gets a new entry, which makes the Dock load its icon again.
    /// Does nothing (no write, no restart) if there is nothing to change.
    public func apply(removing: [URL], inserting: [URL], at anchor: URL?) throws {
        if removing.isEmpty && inserting.isEmpty { return }
        let edit = Edit(removing: removing, inserting: inserting, anchor: anchor)
        if let held {
            // The Dock may drop icons by itself before the release.
            if held.isEmpty, let current = prefs.read() { try backUp(current) }
            self.held = held + [edit]
            return
        }
        guard let current = prefs.read() else { throw DockError.unreadable }
        let entries = Self.apply(edit, to: current)
        if (entries as NSArray).isEqual(to: current) { return }
        try replace(current, with: entries)
    }

    /// Pins an app the user put in the Dock, whatever held edits say about it, in front of `next`
    /// or at the end. `byDock`: the Dock took it already and will list it by itself.
    public func place(_ app: URL, before next: URL?, byDock: Bool) throws {
        held = held?.map { edit in
            var edit = edit
            edit.removing.removeAll { Self.path($0) == Self.path(app) }
            edit.inserting.removeAll { Self.path($0) == Self.path(app) }
            return edit
        }
        try apply(removing: byDock ? [] : [app], inserting: [app], at: next)
    }

    private static func apply(_ edit: Edit, to current: [DockEntry]) -> [DockEntry] {
        var index = edit.anchor.flatMap { anchor in
            current.firstIndex { path(of: $0) == path(anchor) }
        }
        let doomed = Set(edit.removing.map(path))
        if let i = index {
            index = i - current[..<i].count { path(of: $0).map(doomed.contains) ?? false }
        }
        var entries = current.filter { !(path(of: $0).map(doomed.contains) ?? false) }

        var pinned = Set(entries.compactMap(path(of:)))
        let new = edit.inserting.filter { pinned.insert(path($0)).inserted }
        entries.insert(contentsOf: new.map(entry(for:)), at: index ?? entries.endIndex)
        return entries
    }

    /// Puts back the list as it was before Nest's first change.
    public func restoreOriginal() throws {
        guard let data = try? Data(contentsOf: original),
            let entries = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [DockEntry]
        else { throw DockError.noBackup }
        guard let current = prefs.read() else { throw DockError.unreadable }
        // Empty only if the user's own Dock was.
        try replace(current, with: entries, mayBeEmpty: true)
        held = nil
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

    /// The only way the Dock is written: never emptied by an edit, and only after a backup.
    private func replace(
        _ current: [DockEntry], with entries: [DockEntry], mayBeEmpty: Bool = false
    ) throws {
        guard mayBeEmpty || !entries.isEmpty else { throw DockError.wouldEmpty }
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
