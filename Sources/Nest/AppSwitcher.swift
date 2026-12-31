import AppKit
import Carbon.HIToolbox
import NestCore
import SwiftUI

/// Command-Tab, or Option-Tab, that also has the apps running without a Dock icon, which macOS
/// leaves out. Uses registered hot keys only, so Nest hears of nothing else that is typed.
@Observable
final class AppSwitcher {
    static let key = "switcherShortcut"
    static let signature: OSType = 0x4E73_7477  // "Nstw"

    enum Shortcut: String {
        case command, option, off
    }

    enum Key: UInt32, CaseIterable {
        case next = 1
        case previous, cancel, right, left, backtick, quit, hide

        /// These two always work, the others only while the switcher is open.
        var opens: Bool { self == .next || self == .previous }
        // ponytail: Q and H are where they are on a US keyboard; look them up if others need it.
        fileprivate var code: Int {
            switch self {
            case .next, .previous: kVK_Tab
            case .cancel: kVK_Escape
            case .right: kVK_RightArrow
            case .left: kVK_LeftArrow
            case .backtick: kVK_ANSI_Grave
            case .quit: kVK_ANSI_Q
            case .hide: kVK_ANSI_H
            }
        }
    }

    /// An app, or one of its windows if it has several.
    struct Entry {
        let app: NSRunningApplication
        var window: AppWindow?
        var isPlaying = false

        var name: String { app.localizedName ?? "" }
        var title: String? {
            guard let title = window?.title, !title.isEmpty, title != name else { return nil }
            return title
        }
        var isShowing: Bool { window.map { !$0.isMinimized } == true && !app.isHidden }
    }

    private(set) var entries: [Entry] = []
    private(set) var selection = 0
    var isOpen: Bool { !entries.isEmpty }

    /// Most recently used first.
    @ObservationIgnored private var recent: [pid_t]
    @ObservationIgnored private let list: () -> [Entry]
    @ObservationIgnored private let isHeld: (Shortcut) -> Bool
    @ObservationIgnored private let onSwitch: (Entry) -> Void
    @ObservationIgnored private var keys: [Key: EventHotKeyRef] = [:]
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var openedAt = Date.distantPast
    @ObservationIgnored private var pointer = CGPoint.zero

    /// `list` gives what to choose from, `isHeld` whether Command or Option is still down.
    init(
        list: @escaping () -> [Entry],
        isHeld: @escaping (Shortcut) -> Bool = {
            CGEventSource.flagsState(.combinedSessionState)
                .contains($0 == .command ? .maskCommand : .maskAlternate)
        },
        onSwitch: @escaping (Entry) -> Void = {
            $0.window?.raise()
            AppLauncher.bringToFront($0.app)
        }
    ) {
        self.list = list
        self.isHeld = isHeld
        self.onSwitch = onSwitch
        recent = Self.windowOrder()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        var pressed = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                var id = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil,
                    &id)
                guard let context, id.signature == AppSwitcher.signature,
                    let key = Key(rawValue: id.id)
                else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated {
                    Unmanaged<AppSwitcher>.fromOpaque(context).takeUnretainedValue().press(key)
                }
                return noErr
            }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    isolated deinit {
        for key in keys.values { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        timer?.invalidate()
    }

    /// The keys that belong to Nest.
    var shortcut = Shortcut.off {
        didSet {
            guard shortcut != oldValue else { return }
            close()
            for key in Key.allCases { register(key, false) }
            SystemSwitcher.setOn(shortcut != .command)
            if shortcut != .off { for key in Key.allCases where key.opens { register(key, true) } }
        }
    }

    private func register(_ key: Key, _ on: Bool) {
        if !on {
            keys.removeValue(forKey: key).map { _ = UnregisterEventHotKey($0) }
        } else if keys[key] == nil {
            let held = shortcut == .command ? cmdKey : optionKey
            var ref: EventHotKeyRef?
            RegisterEventHotKey(
                UInt32(key.code), UInt32(key == .previous ? held | shiftKey : held),
                EventHotKeyID(signature: Self.signature, id: key.rawValue),
                GetApplicationEventTarget(), 0, &ref)
            keys[key] = ref
        }
    }

    // MARK: Choosing

    func press(_ key: Key) {
        // Not while a folder's shortcut is being recorded.
        guard HotKeys.capture == nil else { return }
        switch key {
        case .cancel: close()
        case .next, .right: isOpen ? move(1) : open(backwards: false)
        case .previous, .left, .backtick: isOpen ? move(-1) : open(backwards: true)
        // Without these two, Command-Q would quit the app in front instead of the chosen one.
        case .quit: quit()
        case .hide:
            guard isOpen else { return }
            let app = entries[selection].app
            _ = app.isHidden ? app.unhide() : app.hide()
        }
    }

    private func move(_ step: Int) {
        select((selection + step + entries.count) % entries.count)
    }

    private func select(_ index: Int) {
        guard index != selection else { return }
        selection = index
        announce()
    }

    private func quit() {
        guard isOpen else { return }
        let app = entries[selection].app
        app.terminate()
        let left = entries.filter { $0.app != app }
        guard !left.isEmpty else { return close() }
        selection = min(selection, left.count - 1)
        entries = left
        layOut()
    }

    private func open(backwards: Bool) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let front { use(front) }
        entries = list().enumerated()
            .map { (recent.firstIndex(of: $1.app.processIdentifier) ?? .max, $0, $1) }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
        guard isOpen else { return }
        // Past the app the user is in, all its windows included.
        let next = entries.firstIndex { $0.app.processIdentifier != front } ?? 0
        selection = backwards ? entries.count - 1 : next
        pointer = NSEvent.mouseLocation
        openedAt = .now
        for key in Key.allCases where !key.opens { register(key, true) }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        announce()
    }

    /// Hot keys don't tell when Command or Option is let go.
    func check() {
        guard isOpen else { return }
        if !isHeld(shortcut) { return choose(selection) }
        // A quick tap switches without anything flashing up.
        if panel == nil, openedAt.timeIntervalSinceNow < -0.12 { showPanel() }
        // Only when it moves: a resting pointer must not undo what Tab chose.
        let now = NSEvent.mouseLocation
        if now != pointer, let panel {
            pointer = now
            let layout = SwitcherLayout(count: entries.count, screen: screenWidth)
            if let index = layout.index(at: now, in: panel.frame) { select(index) }
        }
    }

    func choose(_ index: Int) {
        guard entries.indices.contains(index) else { return close() }
        let entry = entries[index]
        close()
        if !entry.app.isTerminated { onSwitch(entry) }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        for key in Key.allCases where !key.opens { register(key, false) }
        panel?.orderOut(nil)
        panel = nil
        entries = []
    }

    // MARK: Order

    @objc private func activated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let app { use(app.processIdentifier) }
    }

    private func use(_ app: pid_t) {
        recent.removeAll { $0 == app }
        recent.insert(app, at: 0)
        // Quit apps drop off the end in time.
        if recent.count > 200 { recent.removeLast() }
    }

    /// The best guess for what was used before Nest started: whose windows are in front.
    private static func windowOrder() -> [pid_t] {
        let windows =
            CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]
        var order: [pid_t] = []
        for window in windows ?? [] where window[kCGWindowLayer as String] as? Int == 0 {
            if let app = window[kCGWindowOwnerPID as String] as? pid_t, !order.contains(app) {
                order.append(app)
            }
        }
        return order
    }

    /// Apps with a Dock icon, and those that lost it to a folder: not menu bar apps.
    static func openApps(in folders: [Folder]) -> [NSRunningApplication] {
        let inFolders = folders.flatMap(\.apps)
        return NSWorkspace.shared.runningApplications.filter { app in
            if app.activationPolicy == .regular { return true }
            guard app.activationPolicy == .accessory, let path = app.bundleURL?.path else {
                return false
            }
            let names = Set([path, app.bundleIdentifier].compactMap(\.self))
            return AppLauncher.openedHidden.contains(path)
                || inFolders.contains { $0.isOpen(in: names) }
        }
    }

    /// The above with their windows. An app that doesn't answer in time is shown without.
    static func entries(in folders: [Folder]) -> [Entry] {
        let apps = openApps(in: folders)
        let windows = AppWindow.all(of: apps.map(\.processIdentifier))
        let playing = AudioOutput.apps()
        return zip(apps, windows).flatMap { app, windows in
            let id = app.bundleIdentifier ?? "-"
            // Browsers play from a helper named after them.
            let isPlaying = playing.contains { $0 == id || $0.hasPrefix(id + ".") }
            return (windows.isEmpty ? [nil] : windows.map(Optional.some)).map {
                Entry(app: app, window: $0, isPlaying: isPlaying)
            }
        }
    }

    // MARK: Showing

    private func announce() {
        let entry = entries[selection]
        let name = [entry.name, entry.title].compactMap(\.self).joined(separator: ", ")
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [
                .announcement: name, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
    }

    @ObservationIgnored private var screen = CGRect.zero
    fileprivate var screenWidth: CGFloat { screen.width }

    private func layOut() {
        let size = SwitcherLayout(count: entries.count, screen: screenWidth).size
        panel?.setFrame(
            CGRect(
                x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                width: size.width, height: size.height), display: true)
    }

    private func showPanel() {
        let mouse = NSEvent.mouseLocation
        guard
            let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? NSScreen.main
        else { return }
        // Never takes the keyboard, so the app in front stays in front until the choice is made.
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Dark whatever is behind it, as the white names need.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = FirstClickView(rootView: SwitcherView(switcher: self))
        self.panel = panel
        self.screen = screen.frame
        layOut()
        panel.orderFrontRegardless()
    }
}

/// Takes clicks though its panel never becomes key.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

/// Shrinks to fit the screen.
struct SwitcherLayout {
    static let padding: CGFloat = 24
    let count: Int
    let cell: CGFloat

    init(count: Int, screen: CGFloat) {
        self.count = count
        cell = min(104, (screen * 0.94 - 2 * Self.padding) / CGFloat(max(count, 1)))
    }

    var icon: CGFloat { cell * 0.9 }
    var size: CGSize {
        CGSize(width: cell * CGFloat(count) + 2 * Self.padding, height: icon + 78)
    }

    func index(at point: CGPoint, in frame: CGRect) -> Int? {
        let index = Int(((point.x - frame.minX - Self.padding) / cell).rounded(.down))
        return frame.contains(point) && (0..<count).contains(index) ? index : nil
    }
}

private struct SwitcherView: View {
    let switcher: AppSwitcher
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let layout = SwitcherLayout(count: switcher.entries.count, screen: switcher.screenWidth)
        let shape = RoundedRectangle(cornerRadius: 40, style: .continuous)
        HStack(spacing: 0) {
            ForEach(Array(switcher.entries.enumerated()), id: \.offset) { index, entry in
                Button {
                    switcher.choose(index)
                } label: {
                    EntryView(
                        entry: entry, isSelected: index == switcher.selection, icon: layout.icon
                    )
                    .frame(width: layout.cell)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    [entry.name, entry.title].compactMap(\.self).joined(separator: ", ")
                )
                .accessibilityAddTraits(index == switcher.selection ? .isSelected : [])
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .background(Color.black.opacity(reduceTransparency ? 0.9 : 0.3), in: shape)
        .glassEffect(.clear, in: shape)
    }
}

private struct EntryView: View {
    let entry: AppSwitcher.Entry
    let isSelected: Bool
    let icon: CGFloat

    var body: some View {
        VStack(spacing: 2) {
            Image(nsImage: entry.app.icon ?? NSWorkspace.shared.icon(for: .application))
                .resizable()
                .frame(width: icon, height: icon)
                // App icons have a clear margin of about a tenth; this shows around the icon.
                .background {
                    RoundedRectangle(cornerRadius: icon * 0.26, style: .continuous)
                        .fill(Color.accentColor.opacity(isSelected ? 0.65 : 0))
                        .padding(icon * 0.025)
                }
            Text(entry.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1 : 0.65))
            HStack(spacing: 3) {
                if entry.isPlaying { Image(systemName: "speaker.wave.2.fill") }
                if !entry.isShowing { Image(systemName: "eye.slash.fill") }
                if let title = entry.title { Text(title) }
            }
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.5))
            .frame(height: 14)
        }
        .lineLimit(1)
        .padding(.horizontal, 3)
    }
}
