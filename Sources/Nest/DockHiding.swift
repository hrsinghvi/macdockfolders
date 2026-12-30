import AppKit

/// Keeps an automatically hiding Dock on screen for a while. There is no public way to do that
/// without restarting the Dock; where this one is missing, the Dock just hides as usual.
enum DockHiding {
    private static let set: (@convention(c) (UInt8) -> Void)? = {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        return dlsym(everywhere, "CoreDockSetAutoHideEnabled").map {
            unsafeBitCast($0, to: (@convention(c) (UInt8) -> Void).self)
        }
    }()
    private static let key = "dockHidingPaused"
    private static let dock = "com.apple.dock" as CFString
    private static let setting = "autohide" as CFString

    /// Remembered on disk, so a crash can't leave the user's setting changed.
    private(set) static var isPaused: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Whether the user has the Dock hide by itself.
    static var isOn: Bool {
        if isPaused { return true }
        CFPreferencesAppSynchronize(dock)
        return CFPreferencesCopyAppValue(setting, dock) as? Bool ?? false
    }

    static func pause() {
        guard let set, !isPaused, isOn else { return }
        isPaused = true
        set(0)
    }

    static func resume() {
        guard isPaused else { return }
        set?(1)
        isPaused = false
        wasPaused = true
    }

    private static var wasPaused = false

    /// The Dock saves the setting in its own time. Call before stopping it.
    static func settle() {
        guard wasPaused else { return }
        wasPaused = false
        CFPreferencesSetAppValue(setting, kCFBooleanTrue, dock)
        CFPreferencesAppSynchronize(dock)
    }

    /// After a crash.
    static func recover() { resume() }
}
