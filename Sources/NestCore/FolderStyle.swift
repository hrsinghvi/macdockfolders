import Foundation

/// How a folder looks and behaves. Every value has a default, and a value an older or newer Nest
/// wrote that can't be read falls back to it, so a style never makes `folders.json` unreadable.
public struct FolderStyle: Codable, Hashable, Sendable {
    public enum Icon: Codable, Hashable, Sendable {
        /// The first four apps.
        case apps
        case emoji(String)
        /// An SF Symbol's name.
        case symbol(String)
    }

    public enum IconSize: String, Codable, CaseIterable, Sendable { case small, medium, large }

    /// Nil is plain glass.
    public var tint: Tint?
    /// From 0, clear, to 1, frosted.
    public var strength = 0.5
    public var icon = Icon.apps
    /// Apps per row and rows per page in the popup: 2, 3 or 4.
    public var grid = 2
    public var iconSize = IconSize.medium
    public var showsNames = true
    /// Nil follows the setting from before folders had their own.
    public var hidesOpenApps: Bool?
    public var shortcut: Shortcut?

    public static let grids = 2...4

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ standard: T) -> T {
            (try? values.decodeIfPresent(T.self, forKey: key)) ?? standard
        }
        tint = read(.tint, nil)
        strength = min(max(read(.strength, strength), 0), 1)
        icon = read(.icon, icon)
        grid = min(max(read(.grid, grid), Self.grids.lowerBound), Self.grids.upperBound)
        iconSize = read(.iconSize, iconSize)
        showsNames = read(.showsNames, showsNames)
        hidesOpenApps = read(.hidesOpenApps, nil)
        shortcut = read(.shortcut, nil)
    }
}

/// An sRGB color, each part from 0 to 1.
public struct Tint: Codable, Hashable, Sendable {
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        (self.red, self.green, self.blue) = (red, green, blue)
    }

    public static let presets: [(name: String, tint: Tint)] = [
        ("Red", Tint(red: 1, green: 0.27, blue: 0.27)),
        ("Orange", Tint(red: 1, green: 0.58, blue: 0.15)),
        ("Yellow", Tint(red: 1, green: 0.82, blue: 0.2)),
        ("Green", Tint(red: 0.27, green: 0.8, blue: 0.4)),
        ("Teal", Tint(red: 0.2, green: 0.78, blue: 0.82)),
        ("Blue", Tint(red: 0.2, green: 0.52, blue: 1)),
        ("Purple", Tint(red: 0.65, green: 0.38, blue: 0.95)),
        ("Pink", Tint(red: 1, green: 0.38, blue: 0.65)),
    ]
}

/// A key combination that opens a folder.
public struct Shortcut: Codable, Hashable, Sendable {
    /// Virtual key code, and Carbon modifier flags, as `RegisterEventHotKey` takes them.
    public var keyCode: UInt32
    public var modifiers: UInt32
    /// The key as shown to the user, such as "K" or "F5".
    public var key: String

    public init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }
}
