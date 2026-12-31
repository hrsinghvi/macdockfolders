import AppKit

/// Opens apps from a folder, if the user wants without the Dock icon macOS gives every open app.
enum AppLauncher {
    /// Key of the setting. Off by default: such an app also has no menus and is not in Command-Tab.
    static let hidingKey = "hideOpenApps"

    static func open(_ app: URL) {
        if UserDefaults.standard.bool(forKey: hidingKey), openHidden(app) { return }
        openNormally(app)
    }

    private nonisolated static func openNormally(_ app: URL) {
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    private typealias Open =
        @convention(c) (
            CFArray, CFURL, CFDictionary,
            @escaping @convention(block) @Sendable (CFTypeRef?, Bool, CFError?) -> Void
        ) -> Void

    /// Has macOS start the app as a background app. The app itself is not changed, so this lasts
    /// until it quits, and an app that is open already is only brought to the front.
    /// There is no public way to do this. False if this macOS doesn't have it.
    private static func openHidden(_ app: URL) -> Bool {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        func key(_ name: String) -> CFString? {
            dlsym(everywhere, name)?.assumingMemoryBound(to: CFString.self).pointee
        }
        guard let symbol = dlsym(everywhere, "_LSOpenURLsWithCompletionHandler"),
            let hidden = key("_kLSOpenOptionUIElementLaunchKey"),
            let activate = key("_kLSOpenOptionActivateKey")
        else { return false }
        let options = [hidden: true, activate: true] as CFDictionary
        unsafeBitCast(symbol, to: Open.self)([] as CFArray, app as CFURL, options) { _, _, _ in
            // Again either way: a background app starts behind the other windows, and opening it once
            // more brings it to the front.
            openNormally(app)
        }
        return true
    }
}
