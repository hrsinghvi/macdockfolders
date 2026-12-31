import AppKit
import Carbon.HIToolbox
import NestCore
import SwiftUI

/// Option-Tab: Command-Tab that also has the apps running without a Dock icon, which macOS leaves
/// out. Uses registered hot keys only, so Nest hears of nothing else that is typed.
@Observable
final class AppSwitcher {
    static let key = "optionTabSwitcher"
    static let signature: OSType = 0x4E73_7477  // "Nstw"

    enum Key: UInt32, CaseIterable {
        case next = 1
        case previous, cancel, right, left

        /// These two always work, the others only while the switcher is open.
        var opens: Bool { self == .next || self == .previous }
        fileprivate var code: Int {
            switch self {
            case .next, .previous: kVK_Tab
            case .cancel: kVK_Escape
            case .right: kVK_RightArrow
            case .left: kVK_LeftArrow
            }
        }
        fileprivate var modifiers: Int { self == .previous ? optionKey | shiftKey : optionKey }
    }

    private(set) var apps: [NSRunningApplication] = []
    private(set) var selection = 0
    var isOpen: Bool { !apps.isEmpty }

    /// Most recently used first.
    @ObservationIgnored private var recent: [pid_t]
    @ObservationIgnored private let list: () -> [NSRunningApplication]
    @ObservationIgnored private let isHeld: () -> Bool
    @ObservationIgnored private let onSwitch: (NSRunningApplication) -> Void
    @ObservationIgnored private var keys: [Key: EventHotKeyRef] = [:]
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var openedAt = Date.distantPast

    /// `list` gives the apps to choose from, `isHeld` whether Option is still down.
    init(
        list: @escaping () -> [NSRunningApplication],
        isHeld: @escaping () -> Bool = {
            CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
        },
        onSwitch: @escaping (NSRunningApplication) -> Void = {
            AppLauncher.bringToFront($0)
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

    /// Whether Option-Tab belongs to Nest.
    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            if !isOn { close() }
            for key in Key.allCases where key.opens { register(key, isOn) }
        }
    }

    private func register(_ key: Key, _ on: Bool) {
        if !on {
            keys.removeValue(forKey: key).map { _ = UnregisterEventHotKey($0) }
        } else if keys[key] == nil {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(
                UInt32(key.code), UInt32(key.modifiers),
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
        case .previous, .left: isOpen ? move(-1) : open(backwards: true)
        }
    }

    private func move(_ step: Int) {
        selection = (selection + step + apps.count) % apps.count
        announce()
    }

    private func open(backwards: Bool) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let front { use(front) }
        apps = list().map { ($0, recent.firstIndex(of: $0.processIdentifier) ?? .max) }
            .sorted { $0.1 < $1.1 }.map(\.0)
        guard isOpen else { return }
        // The first one is where the user already is, unless that app isn't listed.
        let next = apps[0].processIdentifier == front && apps.count > 1 ? 1 : 0
        selection = backwards ? apps.count - 1 : next
        openedAt = .now
        for key in Key.allCases where !key.opens { register(key, true) }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        announce()
    }

    /// Hot keys don't tell when Option is let go.
    func check() {
        guard isOpen else { return }
        if !isHeld() { return choose(selection) }
        // A quick tap switches without anything flashing up.
        if panel == nil, openedAt.timeIntervalSinceNow < -0.12 { showPanel() }
    }

    func choose(_ index: Int) {
        guard apps.indices.contains(index) else { return close() }
        let app = apps[index]
        close()
        if !app.isTerminated { onSwitch(app) }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        for key in Key.allCases where !key.opens { register(key, false) }
        panel?.orderOut(nil)
        panel = nil
        apps = []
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
        let host = FirstClickView(
            rootView: SwitcherView(switcher: self, width: screen.frame.width * 0.9))
        panel.contentView = host
        let size = host.fittingSize
        panel.setFrame(
            CGRect(
                x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }
}

/// Takes clicks though its panel never becomes key.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

private struct SwitcherView: View {
    let switcher: AppSwitcher
    /// The most there is room for.
    let width: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var icon: CGFloat {
        min(80, (width - 40) / CGFloat(max(switcher.apps.count, 1)) - 16)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(Array(switcher.apps.enumerated()), id: \.element.processIdentifier) {
                    index, app in
                    Button {
                        switcher.choose(index)
                    } label: {
                        Image(nsImage: app.icon ?? NSWorkspace.shared.icon(for: .application))
                            .resizable()
                            .frame(width: icon, height: icon)
                            .padding(8)
                            .background(
                                Color.primary.opacity(index == switcher.selection ? 0.18 : 0),
                                in: .rect(cornerRadius: 22)
                            )
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(app.localizedName ?? "")
                    .accessibilityAddTraits(index == switcher.selection ? .isSelected : [])
                }
            }
            Text(name)
                .font(.title3.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .background(
            Color(nsColor: .windowBackgroundColor).opacity(reduceTransparency ? 1 : 0.35), in: shape
        )
        .glassEffect(.regular, in: shape)
    }

    private var name: String {
        let apps = switcher.apps
        return apps.indices.contains(switcher.selection)
            ? apps[switcher.selection].localizedName ?? "" : ""
    }
}
