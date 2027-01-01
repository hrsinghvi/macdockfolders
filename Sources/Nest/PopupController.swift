import AppKit
import NestCore
import SwiftUI

/// Opens folder popups over the Dock.
final class PopupController {
    private struct Open {
        let id: UUID
        let model: PopupModel
        let panel: PopupPanel
    }

    private let coordinator: Coordinator
    private let session: DockSession
    private var open: Open?
    /// On its way back into its icon, until `hiding` takes it off the screen.
    private var closing: Open?
    private var hiding: Task<Void, Never>?
    private var monitors: [Any] = []
    /// The folder whose own Dock icon was just clicked to close it, and when.
    private var closedByIcon: (id: UUID, at: Date)?
    private var link: CADisplayLink?
    private var icon = DockInspector.Tracker()
    /// Where the last click was. A folder app takes a moment to start, and by the time it asks for
    /// its popup the pointer may be anywhere.
    private var lastClick = NSEvent.mouseLocation
    /// The folder icon the mouse button went down on.
    private var pressed: (id: UUID, point: CGPoint, at: Date)?
    /// The folder icon whose click was already dealt with here, before its folder app asks.
    private var handled: (id: UUID, at: Date)?

    init(coordinator: Coordinator, session: DockSession) {
        self.coordinator = coordinator
        self.session = session
        // Watching clicks, unlike reading the Dock, needs no permission.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
            [weak self] event in
            if event.type == .leftMouseDown { self?.mouseDown(event) } else { self?.mouseUp() }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// Also called when the Dock comes or goes, which is no reason to close.
    @objc private func screensChanged() {
        guard let open, !NSScreen.screens.contains(where: { $0.frame == open.panel.frame })
        else { return }
        close()
    }

    private func mouseDown(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        lastClick = point
        pressed = nil
        // Command and Control clicks mean something else to the Dock.
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
            DockInspector.isNear(point),
            let icon = DockInspector.items().first(where: { $0.frame.contains(point) }),
            let folder = session.folder(at: icon.url)
        else { return }
        pressed = (folder.id, point, .now)
    }

    /// Opens a clicked folder at once: starting its folder app takes the Dock a noticeable moment.
    /// Drags and long presses are left to the Dock.
    private func mouseUp() {
        guard let click = pressed else { return }
        pressed = nil
        let point = NSEvent.mouseLocation
        guard hypot(point.x - click.point.x, point.y - click.point.y) < 4,
            click.at.timeIntervalSinceNow > -0.4
        else { return }
        handled = (click.id, .now)
        // The same click may just have closed the popup.
        if let closedByIcon, closedByIcon.id == click.id, closedByIcon.at >= click.at - 0.1 {
            self.closedByIcon = nil
        } else if open?.id != click.id {
            closedByIcon = nil
            show(click.id, naming: false)
        }
    }

    /// A folder app asks for its popup. Usually the click was dealt with already.
    func requested(_ id: UUID) {
        if let handled, handled.id == id, handled.at.timeIntervalSinceNow > -5 {
            // The folder app took the keyboard while it ran.
            open?.panel.makeKey()
            return
        }
        show(id, naming: false)
    }

    /// Opens the folder, or closes it when it is already open. Points at the folder's Dock icon,
    /// or hangs from `menuBarItem` when opened there. A folder that is not in the Dock opens in the
    /// middle of the screen with the pointer.
    func show(_ id: UUID, naming: Bool, menuBarItem: CGRect? = nil) {
        if open?.id == id { return dismiss() }
        // A click on the open folder's icon closes the popup on mouse down, before the folder app
        // asks to show it. That request means "close", so it must not open the popup again.
        let closed = closedByIcon
        closedByIcon = nil
        if !naming, let closed, closed.id == id, closed.at.timeIntervalSinceNow > -2 { return }
        // Still on its way back into the same icon: turn around instead of starting over.
        if let closing, closing.id == id, !naming, coordinator.folder(id) != nil,
            (closing.model.edge == .top) == (menuBarItem != nil)
        {
            hiding?.cancel()
            self.closing = nil
            open = closing
            closing.panel.ignoresMouseEvents = false
            present(closing)
            closing.model.reopen()
            return
        }
        close()
        guard let folder = coordinator.folder(id) else { return }

        icon = DockInspector.Tracker()
        let live = menuBarItem == nil ? icon.frame(of: session.tile(of: folder)) : menuBarItem
        // Without permission no icon can be found, so the Dock's own list decides.
        let inDock = menuBarItem == nil && (live != nil || coordinator.isInDock(folder))
        let edge: DockEdge? = menuBarItem != nil ? .top : inDock ? DockInspector.edge : nil
        let point = inDock ? lastClick : NSEvent.mouseLocation
        guard let screen = Self.screen(nearest: live ?? CGRect(origin: point, size: .zero))
        else { return }
        // Without the room the Dock takes: whether it hides changes while the popup is open.
        var visible = screen.frame
        visible.size.height = screen.visibleFrame.maxY - visible.minY
        let anchor =
            if let menuBarItem {
                menuBarItem
            } else if let edge {
                live.map { PopupPlacement.follow(nil, icon: $0, screen: screen.frame, edge: edge) }
                    ?? PopupPlacement.guess(
                        at: lastClick, tile: DockInspector.tileSize, screen: screen.frame,
                        edge: edge)
            } else {
                CGRect(x: visible.midX, y: visible.midY, width: 0, height: 0)
            }
        let edit = { [session] change in try session.edit(id, change) }
        let model = PopupModel(
            load: { [coordinator] in coordinator.folder(id) },
            anchor: anchor, screen: screen.frame, visible: visible,
            edge: edge,
            actions: .init(
                launch: { [coordinator] app in
                    if let folder = coordinator.folder(id) { AppLauncher.open(app, from: folder) }
                },
                remove: { [coordinator] app in
                    try edit { try coordinator.remove(app, from: id) }
                },
                rename: { [coordinator] name in
                    try edit { try coordinator.rename(id, to: name) }
                },
                move: { [coordinator] from, to in
                    try edit { try coordinator.move(in: id, from: from, to: to) }
                },
                dragOut: { [weak self, session] app, moved, finished in
                    guard let open = self?.open else { return false }
                    // The panel covers the screen, and would take the drop instead of the Dock.
                    // Under the popup itself it has to: a window behind could take the app.
                    let started = session.dragOut(
                        app, of: id, dissolving: true,
                        moved: {
                            moved($0)
                            open.panel.ignoresMouseEvents = open.model.drag?.outside != false
                        },
                        finished: {
                            open.panel.ignoresMouseEvents = false
                            finished($0)
                        })
                    if started { open.panel.ignoresMouseEvents = true }
                    return started
                },
                close: { [weak self] in self?.close() },
                openAll: { [coordinator] in
                    if let folder = coordinator.folder(id) { AppLauncher.openAll(folder) }
                }))

        let panel = PopupPanel(model: model, screen: screen)
        panel.title = folder.name
        let open = Open(id: id, model: model, panel: panel)
        self.open = open
        present(open)
        // One turn later, so the hidden state is on screen for the spring to start from.
        DispatchQueue.main.async {
            model.shown = true
            if naming { model.startNaming() }
        }
    }

    private func present(_ open: Open) {
        session.popupOpened()
        open.panel.makeKeyAndOrderFront(nil)
        watchClicks()
        if let edge = open.model.edge, edge != .top {
            link = open.panel.displayLink(target: self, selector: #selector(followIcon))
            link?.add(to: .main, forMode: .common)
        }
    }

    func close() {
        guard let open else { return }
        self.open = nil
        link?.invalidate()
        link = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        open.model.finishDrop()
        open.model.commitName()
        open.model.shown = false
        session.popupClosed()
        open.panel.ignoresMouseEvents = true
        closing = open
        hiding = Task {
            try? await Task.sleep(for: .seconds(PopupView.closing + 0.04))
            guard !Task.isCancelled else { return }
            open.panel.orderOut(nil)
            if closing?.panel === open.panel { closing = nil }
        }
    }

    /// Closes unless a typed name could not be saved; then the popup stays to show why.
    private func dismiss() {
        if open?.model.commitName() == true { close() }
    }

    /// Clicks in other apps reach only the global monitor, clicks in Nest only the local one.
    private func watchClicks() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
            self?.clickedOutside(event)
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            if let panel = self?.open?.panel, event.window !== panel || !panel.hits(event) {
                self?.clickedOutside(event)
            }
            return event
        }
        monitors = [global, local].compactMap(\.self)
    }

    private func clickedOutside(_ event: NSEvent) {
        guard let open else { return }
        if event.type == .leftMouseDown, open.model.edge != .top,
            open.model.anchor.contains(NSEvent.mouseLocation)
        {
            closedByIcon = (open.id, .now)
        }
        dismiss()
    }

    @objc private func followIcon() {
        guard let open, let folder = coordinator.folder(open.id),
            let frame = icon.frame(of: session.tile(of: folder))
        else { return }
        open.model.follow(icon: frame)
    }

    /// Nearest rather than containing: an auto-hidden Dock's icons are off screen.
    private static func screen(nearest anchor: CGRect) -> NSScreen? {
        func distance(_ frame: CGRect) -> CGFloat {
            hypot(
                max(frame.minX - anchor.midX, 0, anchor.midX - frame.maxX),
                max(frame.minY - anchor.midY, 0, anchor.midY - frame.maxY))
        }
        return NSScreen.screens.min { distance($0.frame) < distance($1.frame) }
    }
}

/// Covers the screen but is see-through outside the glass. Takes typing without activating Nest.
final class PopupPanel: NSPanel {
    private let model: PopupModel

    init(model: PopupModel, screen: NSScreen) {
        self.model = model
        super.init(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: PopupView(model: model))
        host.sizingOptions = []
        contentView = host
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }

    /// The panel is as big as the screen; AppKit must not push it below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    func hits(_ event: NSEvent) -> Bool {
        let point = event.locationInWindow
        return model.frame.contains(CGPoint(x: point.x, y: frame.height - point.y))
    }

    override func sendEvent(_ event: NSEvent) {
        // Esc must arrive before a focused control swallows it, except while an input method
        // is composing text.
        let composing = (firstResponder as? NSTextView)?.hasMarkedText() == true
        if event.type == .keyDown, event.keyCode == 53, !composing {
            model.escape()
        } else {
            super.sendEvent(event)
        }
    }
}
