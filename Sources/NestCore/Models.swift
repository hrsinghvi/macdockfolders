import AppKit

/// An app inside a folder. Safari web apps are ordinary `.app` bundles too.
public struct AppRef: Codable, Hashable, Sendable {
    public var path: String
    public var bundleID: String?

    /// Nil unless `url` is an existing `.app` bundle.
    public init?(url: URL) {
        var isDirectory: ObjCBool = false
        guard url.isFileURL, url.pathExtension == "app",
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return nil }
        path = url.standardizedFileURL.path
        bundleID = Bundle(url: url)?.bundleIdentifier
    }

    /// Where the app is now. Follows moved apps by bundle id; nil when it is gone.
    public func resolvedURL() -> URL? {
        if FileManager.default.fileExists(atPath: path) { return URL(filePath: path) }
        guard let bundleID else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    /// The same app, also when it was moved since it was put in the folder.
    public func isSame(as app: AppRef) -> Bool {
        path == app.path || resolvedURL()?.standardizedFileURL.path == app.path
    }

    /// `open` has the paths and bundle ids of open apps: an app may have moved since.
    public func isOpen(in open: Set<String>) -> Bool {
        open.contains(path) || bundleID.map(open.contains) == true
    }

    public var name: String {
        URL(filePath: path).deletingPathExtension().lastPathComponent
    }
}

public struct Folder: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var apps: [AppRef]
    public var style: FolderStyle

    public init(
        id: UUID = UUID(), name: String, apps: [AppRef], style: FolderStyle = FolderStyle()
    ) {
        self.id = id
        self.name = name
        self.apps = apps
        self.style = style
    }

    /// Folders from before 0.2 have no style.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        apps = try values.decode([AppRef].self, forKey: .apps)
        style = try values.decodeIfPresent(FolderStyle.self, forKey: .style) ?? FolderStyle()
    }

    /// Whether the Dock icon looks the same as another version of the folder's.
    public func hasSameIcon(as other: Folder) -> Bool {
        style.tint == other.style.tint && style.strength == other.style.strength
            && style.icon == other.style.icon
            && (style.icon != .apps || apps.prefix(4) == other.apps.prefix(4))
    }
}

/// One icon in the Dock. `frame` is in Cocoa global coordinates (origin bottom-left).
public struct DockItem: Hashable, Sendable {
    public let url: URL
    public let frame: CGRect

    public init(url: URL, frame: CGRect) {
        self.url = url
        self.frame = frame
    }
}

/// The side of the screen a popup points at. `top` is the menu bar; the Dock is never there.
public enum DockEdge: String, Sendable { case bottom, left, right, top }

/// Written by a folder app to `NestPaths.inbox` when apps are dropped on it.
public struct AddRequest: Codable, Sendable {
    public let folder: UUID
    public let paths: [String]

    public init(folder: UUID, paths: [String]) {
        self.folder = folder
        self.paths = paths
    }
}

public enum NestPaths {
    public static let bundleID = "dev.nest.app"
    public static let inboxNotification = "dev.nest.inbox"
    public static let support = URL.applicationSupportDirectory.appending(path: "Nest")
    public static let inbox = support.appending(path: "inbox")
    public static let backups = support.appending(path: "backups")
    public static let folderApps = URL.homeDirectory.appending(path: "Applications/Nest")
}
