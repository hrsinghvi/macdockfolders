import AppKit

public struct StubError: LocalizedError {
    public let errorDescription: String?
}

/// Writes the small app that stands for a folder in the Dock.
public struct StubBuilder {
    private let directory: URL
    private let stubBinary: URL
    private var files: FileManager { .default }

    public init(directory: URL, stubBinary: URL) {
        self.directory = directory
        self.stubBinary = stubBinary
    }

    /// Replaces any older app of the same folder, whatever its name. On failure the older app stays.
    /// Throws `CocoaError.fileWriteFileExists` when another app already has the name.
    @discardableResult
    public func build(_ folder: Folder) throws -> URL {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        // Same volume as `directory`, so the swap below only renames.
        let work = try files.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory,
            create: true)
        defer { try? files.removeItem(at: work) }

        let new = work.appending(path: "new.app")
        try write(folder, to: new, iconset: work.appending(path: "icon.iconset"))

        let target = directory.appending(path: Self.fileName(folder.name) + ".app")
        var moved: [(from: URL, to: URL)] = []
        do {
            for old in bundles(of: folder.id) {
                let parked = work.appending(path: "old-\(moved.count).app")
                try files.moveItem(at: old, to: parked)
                moved.append((old, parked))
            }
            try files.moveItem(at: new, to: target)
        } catch {
            for old in moved { try? files.moveItem(at: old.to, to: old.from) }
            throw error
        }
        return target
    }

    public func delete(_ id: UUID) throws {
        for app in bundles(of: id) { try files.removeItem(at: app) }
    }

    private func bundles(of id: UUID) -> [URL] {
        let entries = try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return (entries ?? []).filter {
            let info = NSDictionary(contentsOf: $0.appending(path: "Contents/Info.plist"))
            return $0.pathExtension == "app" && info?["NestFolderID"] as? String == id.uuidString
        }
    }

    private static func fileName(_ name: String) -> String {
        let safe = name.replacing("/", with: "-").replacing(":", with: "-")
            .drop { $0 == "." || $0.isWhitespace }
        return safe.isEmpty ? "Folder" : String(safe)
    }

    private func write(_ folder: Folder, to app: URL, iconset: URL) throws {
        let contents = app.appending(path: "Contents")
        let binary = contents.appending(path: "MacOS/NestStub")
        let resources = contents.appending(path: "Resources")
        for directory in [binary.deletingLastPathComponent(), resources, iconset] {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        // Written, not copied: a copy would carry over the download quarantine of Nest itself,
        // and macOS would refuse to open the folder.
        try Data(contentsOf: stubBinary).write(to: binary)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let info: [String: Any] = [
            "CFBundleExecutable": "NestStub",
            "CFBundleIconFile": "icon",
            "CFBundleIdentifier": "dev.nest.folder.\(folder.id.uuidString)",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": folder.name,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "CFBundleDocumentTypes": [
                [
                    "CFBundleTypeName": "Application",
                    "CFBundleTypeRole": "Viewer",
                    "LSHandlerRank": "Alternate",
                    "LSItemContentTypes": ["com.apple.application-bundle"],
                ]
            ],
            "LSMinimumSystemVersion": "26.0",
            "LSUIElement": true,
            "NestFolderID": folder.id.uuidString,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))

        let apps = folder.apps.compactMap { $0.resolvedURL() }
        for points in [16, 32, 128, 256, 512] {
            for (scale, suffix) in [(1, ""), (2, "@2x")] {
                let image = FolderIcon.render(apps: apps, size: points * scale)
                let bitmap = image.representations.first as? NSBitmapImageRep
                try bitmap?.representation(using: .png, properties: [:])?
                    .write(to: iconset.appending(path: "icon_\(points)x\(points)\(suffix).png"))
            }
        }
        let icon = resources.appending(path: "icon.icns")
        try run("/usr/bin/iconutil", "-c", "icns", "-o", icon.path, iconset.path)
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
    }

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw StubError(
                errorDescription:
                    "Could not build the folder app. \(String(decoding: data, as: UTF8.self))")
        }
    }
}
