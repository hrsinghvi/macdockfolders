import AppKit

/// Lets a row be dragged out of an open menu, which `NSMenu` can't do itself. The menu stays a
/// normal one: this only watches the mouse button while it is open.
final class MenuDrag {
    private let menu: NSMenu
    /// The file a menu row stands for, or nil when it can't be dragged.
    private let file: (NSMenuItem) -> URL?
    private let drag: DockDrag
    private var timer: Timer?
    private var wasPressed = true
    private var press: (file: URL, at: CGPoint)?
    init(
        menu: NSMenu, file: @escaping (NSMenuItem) -> URL?,
        onDrop: @escaping (_ file: URL, _ icon: URL) -> Void
    ) {
        drag = DockDrag(onDrop: onDrop)
        self.menu = menu
        self.file = file
    }

    func menuOpened() {
        // The press that opened the menu doesn't count.
        wasPressed = true
        press = nil
        timer?.invalidate()
        // Menus hide mouse events from the app that shows them.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func menuClosed() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let pressed = NSEvent.pressedMouseButtons == 1
        defer { wasPressed = pressed }
        guard pressed else {
            press = nil
            return
        }
        let mouse = NSEvent.mouseLocation
        if !wasPressed {
            press = menu.highlightedItem.flatMap(file).map { ($0, mouse) }
        } else if let press, hypot(mouse.x - press.at.x, mouse.y - press.at.y) > 6 {
            self.press = nil
            menuClosed()
            menu.cancelTrackingWithoutAnimation()
            // macOS cancels a drag that starts while the menu is still closing.
            Task {
                try? await Task.sleep(for: .milliseconds(60))
                drag.start(press.file)
            }
        }
    }
}

/// Drags an app or a folder app as the Dock expects one. The drag starts from a small window of its
/// own, so it doesn't matter what becomes of the view the press was on.
final class DockDrag: NSObject, NSDraggingSource {
    enum End {
        /// Something took it, usually the Dock.
        case taken(at: CGPoint)
        /// Dropped right on a Dock icon, and the Dock made no room beside it.
        case onIcon(URL)
        case cancelled
    }

    /// Whether an icon takes the drop itself, as folders do.
    private let accepts: (_ icon: URL) -> Bool
    /// With this, what becomes of the icon after a cancelled drag is up to the caller too.
    private let onMove: ((CGPoint) -> Void)?
    private let onEnd: (_ file: URL, End) -> Void
    private var tap: ClickTap?
    private var isDropping = false
    private var dragged: URL?
    private var origin: NSPanel?
    /// Held while dragging: the row that began it may be gone before the drop.
    private var dragging: DockDrag?

    init(
        accepts: @escaping (_ icon: URL) -> Bool = { _ in false },
        onMove: ((CGPoint) -> Void)? = nil,
        onEnd: @escaping (_ file: URL, End) -> Void
    ) {
        self.accepts = accepts
        self.onMove = onMove
        self.onEnd = onEnd
    }

    convenience init(onDrop: @escaping (_ file: URL, _ icon: URL) -> Void) {
        self.init(onEnd: { file, end in
            if case .onIcon(let icon) = end { onDrop(file, icon) }
        })
    }

    /// Takes over from a control in `window` that is still tracking the press.
    func start(_ file: URL, takingOver window: NSWindow?) {
        // Ends that tracking, far from everything so nothing counts as clicked.
        if let window,
            let release = NSEvent.mouseEvent(
                with: .leftMouseUp, location: CGPoint(x: -10_000, y: -10_000), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        {
            NSApp.postEvent(release, atStart: true)
        }
        // As with menus, a drag that starts before tracking is over gets cancelled.
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            start(file)
        }
    }

    func start(_ file: URL) {
        guard NSEvent.pressedMouseButtons == 1 else { return onEnd(file, .cancelled) }
        let mouse = NSEvent.mouseLocation
        let size: CGFloat = 64
        let panel = NSPanel(
            contentRect: CGRect(
                x: mouse.x - size / 2, y: mouse.y - size / 2, width: size, height: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        let view = NSView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        panel.contentView = view
        panel.orderFrontRegardless()
        origin = panel

        guard
            let event = NSEvent.mouseEvent(
                with: .leftMouseDragged, location: CGPoint(x: size / 2, y: size / 2),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)
        else { return onEnd(file, .cancelled) }
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(view.bounds, contents: NSWorkspace.shared.icon(forFile: file.path))
        dragged = file
        dragging = self
        isDropping = false
        tap = ClickTap(releases: true) { [weak self] in self?.release(at: $0) }
        view.beginDraggingSession(with: [item], event: event, source: self)
    }

    /// The Dock refuses drops right on an app's icon, though it may have made room next to it.
    /// Moves such a drop over there.
    private func release(at point: CGPoint) -> (() -> Void)? {
        guard !isDropping, dragged != nil, DockInspector.isNear(point),
            let icon = DockInspector.items().first(where: { $0.frame.contains(point) }),
            icon.url.path != dragged?.standardizedFileURL.path, !accepts(icon.url)
        else { return nil }
        isDropping = true
        return { [self] in Task { await dropBeside(icon.frame, from: point) } }
    }

    private func dropBeside(_ icon: CGRect, from point: CGPoint) async {
        let edge = DockInspector.edge
        var beside = point
        if edge == .bottom || edge == .top {
            beside.x = point.x < icon.midX ? icon.minX : icon.maxX
        } else {
            beside.y = point.y < icon.midY ? icon.minY : icon.maxY
        }
        for attempt in 0..<20 {
            if let gap = DockInspector.gap(in: DockInspector.items(), near: point, edge: edge) {
                post(.leftMouseDragged, at: gap)
                try? await Task.sleep(for: .milliseconds(50))
                return post(.leftMouseUp, at: gap)
            }
            // Between two icons is where the Dock makes room.
            if attempt == 0 { post(.leftMouseDragged, at: beside) }
            try? await Task.sleep(for: .milliseconds(25))
        }
        post(.leftMouseDragged, at: point)
        post(.leftMouseUp, at: point)
    }

    private func post(_ type: CGEventType, at point: CGPoint) {
        let height = NSScreen.screens.first?.frame.height ?? 0
        CGEvent(
            mouseEventSource: nil, mouseType: type,
            mouseCursorPosition: CGPoint(x: point.x, y: height - point.y), mouseButton: .left
        )?.post(tap: .cgSessionEventTap)
    }

    /// Not `.copy` or `.delete`: a folder dropped on the desktop or Trash must stay where it is.
    func draggingSession(
        _: NSDraggingSession, sourceOperationMaskFor _: NSDraggingContext
    ) -> NSDragOperation { .generic }

    func draggingSession(_ session: NSDraggingSession, movedTo point: NSPoint) {
        session.animatesToStartingPositionsOnCancelOrFail =
            onMove == nil && !DockInspector.isNear(point)
        onMove?(point)
    }

    func draggingSession(
        _: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation
    ) {
        if let dragged {
            // With the button still down, Esc ended the drag.
            if NSEvent.pressedMouseButtons == 0, !operation.isEmpty {
                onEnd(dragged, .taken(at: point))
            } else if NSEvent.pressedMouseButtons == 0,
                let icon = DockInspector.items().first(where: { $0.frame.contains(point) }),
                icon.url.path != dragged.standardizedFileURL.path
            {
                onEnd(dragged, .onIcon(icon.url))
            } else {
                onEnd(dragged, .cancelled)
            }
        }
        dragged = nil
        tap = nil
        origin?.orderOut(nil)
        origin = nil
        dragging = nil
    }
}
