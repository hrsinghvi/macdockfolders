import AppKit

/// Whether the user has the Dock hide by itself. Nest never changes that, not even for a moment:
/// a Dock that doesn't hide takes its own space, and macOS moves all windows out of it.
enum DockHiding {
    private static let dock = "com.apple.dock" as CFString

    static var isOn: Bool {
        CFPreferencesAppSynchronize(dock)
        return CFPreferencesCopyAppValue("autohide" as CFString, dock) as? Bool ?? false
    }

    /// Nest used to turn hiding off while a folder was open. Undoes that if it ended meanwhile.
    static func recover() {
        let key = "dockHidingPaused"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard UserDefaults.standard.bool(forKey: key),
            let set = dlsym(everywhere, "CoreDockSetAutoHideEnabled")
        else { return }
        unsafeBitCast(set, to: (@convention(c) (UInt8) -> Void).self)(1)
    }
}
