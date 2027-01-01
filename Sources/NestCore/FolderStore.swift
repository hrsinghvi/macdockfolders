import Foundation

public enum FolderStoreError: Error, Equatable {
    case unknownFolder(UUID)
    case badIndex
}

/// Folders and their apps, kept in `folders.json`. The source of truth.
public final class FolderStore {
    public private(set) var folders: [Folder] = []
    private let file: URL

    /// Throws on an unreadable or corrupt file, so it is never overwritten.
    public init(directory: URL) throws {
        file = directory.appending(path: "folders.json")
        if FileManager.default.fileExists(atPath: file.path) {
            folders = try JSONDecoder().decode([Folder].self, from: Data(contentsOf: file))
        }
    }

    public func create(name: String, apps: [AppRef]) throws -> Folder {
        var unique: [AppRef] = []
        for app in apps where !unique.contains(where: { $0.isSame(as: app) }) {
            unique.append(app)
        }
        let folder = Folder(
            name: Self.sanitized(name, existing: folders.map(\.name)), apps: unique)
        try save(folders + [folder])
        return folder
    }

    public func add(_ app: AppRef, to id: UUID) throws {
        try update(id) { folder in
            if !folder.apps.contains(where: { $0.isSame(as: app) }) { folder.apps.append(app) }
        }
    }

    /// Returns the apps to put back in the Dock: the removed one, plus the last
    /// one left if that dissolved the folder.
    public func remove(
        _ app: AppRef, from id: UUID, dissolving: Bool = true
    ) throws -> [AppRef] {
        let i = try index(of: id)
        var new = folders
        guard let j = new[i].apps.firstIndex(where: { $0.path == app.path }) else { return [] }
        var returned = [new[i].apps.remove(at: j)]
        if dissolving, new[i].apps.count < 2 {
            returned += new.remove(at: i).apps
        }
        try save(new)
        return returned
    }

    public func delete(_ id: UUID) throws {
        var new = folders
        new.remove(at: try index(of: id))
        try save(new)
    }

    /// Goes back to folders as they were before a change that failed halfway.
    public func restore(_ old: [Folder]) throws {
        if folders != old { try save(old) }
    }

    /// `to` is the app's index after the move.
    public func move(in id: UUID, from: Int, to: Int) throws {
        try update(id) { folder in
            guard folder.apps.indices.contains(from), folder.apps.indices.contains(to) else {
                throw FolderStoreError.badIndex
            }
            folder.apps.insert(folder.apps.remove(at: from), at: to)
        }
    }

    public func rename(_ id: UUID, to name: String) throws {
        let others = folders.filter { $0.id != id }.map(\.name)
        try update(id) { $0.name = Self.sanitized(name, existing: others) }
    }

    public func setStyle(_ style: FolderStyle, of id: UUID) throws {
        try update(id) { $0.style = style }
    }

    /// A name that is safe as a file name and not already taken.
    public static func sanitized(_ name: String, existing: [String]) -> String {
        var base = String(
            // Not `CharacterSet.controlCharacters`, which has the joiners inside emoji.
            name.unicodeScalars.filter { $0.properties.generalCategory != .control }
        )
        .replacing("/", with: "-")
        .replacing(":", with: "-")
        base = String(base.drop { $0 == "." || $0.isWhitespace })
        // File names are limited to 255 bytes; leave room for " 2.app".
        while base.utf8.count > 200 { base.removeLast() }
        base = base.trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "Folder" }

        // The default macOS file system ignores case.
        let taken = Set(existing.map { $0.lowercased() })
        var result = base
        var number = 2
        while taken.contains(result.lowercased()) {
            result = "\(base) \(number)"
            number += 1
        }
        return result
    }

    private func index(of id: UUID) throws -> Int {
        guard let i = folders.firstIndex(where: { $0.id == id }) else {
            throw FolderStoreError.unknownFolder(id)
        }
        return i
    }

    private func update(_ id: UUID, _ change: (inout Folder) throws -> Void) throws {
        let i = try index(of: id)
        var new = folders
        try change(&new[i])
        try save(new)
    }

    /// Memory changes only once the file is written.
    private func save(_ new: [Folder]) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(new).write(to: file, options: .atomic)
        folders = new
    }
}
