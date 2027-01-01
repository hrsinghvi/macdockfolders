import AppKit
import NestCore

/// Opens apps from a folder, if the user wants without the Dock icon macOS gives every open app.
enum AppLauncher {
    /// Key of the setting folders without their own follow. Off by default: such an app also has no
    /// menus and is not in Command-Tab.
    static let hidingKey = "hideOpenApps"

    static func hides(_ folder: Folder) -> Bool {
        folder.style.hidesOpenApps ?? UserDefaults.standard.bool(forKey: hidingKey)
    }

    /// Paths of apps opened without a Dock icon, which may leave their folder while they run.
    private(set) static var openedHidden: Set<String> = []

    private static var hiding: Set<AppRef> = []

    /// Gives apps that shouldn't be hidden anymore, as the setting was turned off or they left the
    /// folder, their menus and Dock icon while they run. There is no way back until they quit.
    static func update(_ folders: [Folder]) {
        let now = Set(folders.filter(hides).flatMap(\.apps))
        let shown = hiding.subtracting(now)
        hiding = now
        guard !shown.isEmpty else { return }
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .accessory {
            let names = Set([app.bundleURL?.path, app.bundleIdentifier].compactMap(\.self))
            guard let url = app.bundleURL, shown.contains(where: { $0.isOpen(in: names) }) else {
                continue
            }
            openedHidden.remove(url.standardizedFileURL.path)
            openNormally(url, activates: app.isActive)
        }
    }

    static func open(_ app: URL, from folder: Folder) {
        if hides(folder), openHidden(app) {
            openedHidden.insert(app.standardizedFileURL.path)
            return
        }
        openNormally(app)
    }

    /// Asks first when that is a lot of apps.
    static func openAll(_ folder: Folder) {
        let apps = folder.apps.compactMap { $0.resolvedURL() }
        if apps.count > 8 {
            let alert = NSAlert()
            alert.messageText = "Open all \(apps.count) apps in “\(folder.name)”?"
            alert.addButton(withTitle: "Open All")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        for app in apps { open(app, from: folder) }
    }

    /// Opened again rather than activated: macOS only lets the app in front do that. A hidden app
    /// stays hidden.
    static func bringToFront(_ app: NSRunningApplication) {
        guard let url = app.bundleURL else {
            app.activate()
            return
        }
        if app.activationPolicy != .regular, openHidden(url) { return }
        openNormally(url)
    }

    private nonisolated static func openNormally(_ app: URL, activates: Bool = true) {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = activates
        NSWorkspace.shared.openApplication(at: app, configuration: options)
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
        let open = unsafeBitCast(symbol, to: Open.self)
        // Values the callback can take along; they are constants of LaunchServices.
        nonisolated(unsafe) let options = [hidden: true, activate: true] as CFDictionary
        open([] as CFArray, app as CFURL, options) { _, _, error in
            if error != nil { return openNormally(app) }
            // A background app starts behind the other windows; opening it again brings it to the
            // front. A normal open would give it its Dock icon back.
            open([] as CFArray, app as CFURL, options) { _, _, _ in }
        }
        return true
    }
}
