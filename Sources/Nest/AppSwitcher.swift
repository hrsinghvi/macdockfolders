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

    /// Kept after closing, for the moment the row takes to fade.
    private(set) var apps: [NSRunningApplication] = []
    private(set) var selection = 0
    private(set) var isOpen = false

    /// Most recently used first.
    @ObservationIgnored private var recent: [pid_t]
    @ObservationIgnored private let list: () -> [NSRunningApplication]
    @ObservationIgnored private let isHeld: (Shortcut) -> Bool
    @ObservationIgnored private let onSwitch: (NSRunningApplication) -> Void
    @ObservationIgnored private let onQuit: (NSRunningApplication) -> Void
    /// Where the pointer was when an app was quit. Until another app is chosen, letting go then
    /// switches to nothing.
    @ObservationIgnored private var quitAt: CGPoint?
    @ObservationIgnored private var keys: [Key: EventHotKeyRef] = [:]
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var fading: NSPanel?
    @ObservationIgnored private var pointer = CGPoint.zero

    /// `list` gives what to choose from, `isHeld` whether Command or Option is still down.
    init(
        list: @escaping () -> [NSRunningApplication],
        isHeld: @escaping (Shortcut) -> Bool = {
            CGEventSource.flagsState(.combinedSessionState)
                .contains($0 == .command ? .maskCommand : .maskAlternate)
        },
        onSwitch: @escaping (NSRunningApplication) -> Void = {
            AppLauncher.bringToFront($0)
        },
        onQuit: @escaping (NSRunningApplication) -> Void = { $0.terminate() }
    ) {
        self.list = list
        self.isHeld = isHeld
        self.onSwitch = onSwitch
        self.onQuit = onQuit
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
            let app = apps[selection]
            _ = app.isHidden ? app.unhide() : app.hide()
        }
    }

    private func move(_ step: Int) {
        quitAt = nil
        select((selection + step + apps.count) % apps.count)
    }

    private func select(_ index: Int) {
        guard index != selection else { return }
        selection = index
        announce()
    }

    private func quit() {
        guard isOpen else { return }
        let app = apps[selection]
        onQuit(app)
        quitAt = NSEvent.mouseLocation
        let left = apps.filter { $0 != app }
        guard !left.isEmpty else { return close() }
        selection = min(selection, left.count - 1)
        apps = left
    }

    private func open(backwards: Bool) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let front { use(front) }
        apps = list().enumerated()
            .map { (recent.firstIndex(of: $1.processIdentifier) ?? .max, $0, $1) }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
        guard !apps.isEmpty else { return }
        isOpen = true
        fading?.orderOut(nil)
        // The first one is where the user already is, unless that app isn't listed.
        let next = apps.firstIndex { $0.processIdentifier != front } ?? 0
        selection = backwards ? apps.count - 1 : next
        pointer = NSEvent.mouseLocation
        quitAt = nil
        for key in Key.allCases where !key.opens { register(key, true) }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.panel == nil { self.showPanel() }
                self.check()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        announce()
    }

    /// Hot keys don't tell when Command or Option is let go.
    func check() {
        guard isOpen else { return }
        if !isHeld(shortcut) { return quitAt == nil ? choose(selection) : close() }
        // Only when it moves: a resting pointer must not undo what Tab chose.
        let now = NSEvent.mouseLocation
        if now != pointer, panel != nil {
            pointer = now
            // Quitting moves the icons, so a slip of the pointer is no choice.
            if let quitAt, hypot(now.x - quitAt.x, now.y - quitAt.y) > 60 { self.quitAt = nil }
            let layout = SwitcherLayout(count: apps.count, screen: screen.width)
            if let index = layout.index(at: now, in: layout.frame(in: screen)) { select(index) }
        }
    }

    func choose(_ index: Int) {
        guard isOpen, apps.indices.contains(index) else { return close() }
        let app = apps[index]
        close()
        if !app.isTerminated { onSwitch(app) }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        for key in Key.allCases where !key.opens { register(key, false) }
        isOpen = false
        guard let panel else { return }
        self.panel = nil
        fading = panel
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.14
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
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

    // MARK: Showing

    private func announce() {
        guard let name = apps[selection].localizedName else { return }
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [
                .announcement: name, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
    }

    @ObservationIgnored private var screen = CGRect.zero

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
        self.screen = screen.frame
        let host = FirstClickView(
            rootView: SwitcherView(switcher: self, screen: screen.frame.width))
        host.sizingOptions = []
        panel.contentView = host
        // As wide as the screen, so that the row can shrink smoothly when an app is quit. Clicks
        // beside it go through.
        let height = SwitcherLayout.tallest
        panel.setFrame(
            CGRect(
                x: screen.frame.minX, y: screen.frame.midY - height / 2,
                width: screen.frame.width, height: height), display: true)
        self.panel = panel
        panel.orderFrontRegardless()
    }
}

/// Takes clicks though its panel never becomes key.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

/// Shrinks to fit the screen.
struct SwitcherLayout {
    static let padding: CGFloat = 20
    /// Room for the biggest row, and for it to bounce a little.
    static let tallest: CGFloat = 200
    let count: Int
    let icon: CGFloat

    init(count: Int, screen: CGFloat) {
        self.count = count
        icon = min(128, (screen * 0.94 - 2 * Self.padding) / CGFloat(max(count, 1)))
    }

    var size: CGSize {
        CGSize(
            width: icon * CGFloat(count) + 2 * Self.padding, height: icon + 2 * Self.padding)
    }

    /// In the middle of the screen.
    func frame(in screen: CGRect) -> CGRect {
        CGRect(
            x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
            width: size.width, height: size.height)
    }

    func index(at point: CGPoint, in frame: CGRect) -> Int? {
        let index = Int(((point.x - frame.minX - Self.padding) / icon).rounded(.down))
        return frame.contains(point) && (0..<count).contains(index) ? index : nil
    }
}

private struct SwitcherView: View {
    let switcher: AppSwitcher
    let screen: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let layout = SwitcherLayout(count: switcher.apps.count, screen: screen)
        let shape = RoundedRectangle(cornerRadius: layout.icon * 0.26 + 14, style: .continuous)
        let motion: Animation? = reduceMotion ? nil : .snappy(duration: 0.22)
        HStack(spacing: 0) {
            ForEach(Array(switcher.apps.enumerated()), id: \.element.processIdentifier) {
                index, app in
                Button {
                    switcher.choose(index)
                } label: {
                    Image(nsImage: app.icon ?? NSWorkspace.shared.icon(for: .application))
                        .resizable()
                        .frame(width: layout.icon, height: layout.icon)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
                .accessibilityLabel(app.localizedName ?? "")
                .accessibilityAddTraits(index == switcher.selection ? .isSelected : [])
            }
        }
        // One highlight that glides from app to app.
        .background(alignment: .leading) {
            RoundedRectangle(cornerRadius: layout.icon * 0.26, style: .continuous)
                .fill(Color.gray.opacity(0.7))
                // App icons have a clear margin of about a tenth; this shows around the icon.
                .padding(layout.icon * 0.025)
                .frame(width: layout.icon, height: layout.icon)
                .offset(x: CGFloat(switcher.selection) * layout.icon)
                .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: switcher.selection)
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .background(
            Color(nsColor: .windowBackgroundColor).opacity(reduceTransparency ? 1 : 0), in: shape
        )
        .glassEffect(.clear, in: shape)
        // Glass loses its bright rim in a window that isn't key, as this one never is.
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.7), .white.opacity(0.1), .white.opacity(0.45)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1
            )
            .allowsHitTesting(false)
        }
        .animation(motion, value: switcher.apps)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
