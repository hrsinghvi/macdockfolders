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

/// Drags a folder app as the Dock expects one. The drag starts from a small window of its own, so
/// it doesn't matter what becomes of the view the press was on.
final class DockDrag: NSObject, NSDraggingSource {
    /// Called for a drop right on a Dock icon. The Dock only takes drops between icons.
    private let onDrop: (_ file: URL, _ icon: URL) -> Void
    private var dragged: URL?
    private var origin: NSPanel?
    /// Held while dragging: the row that began it may be gone before the drop.
    private var dragging: DockDrag?

    init(onDrop: @escaping (_ file: URL, _ icon: URL) -> Void) { self.onDrop = onDrop }

    func start(_ file: URL) {
        guard NSEvent.pressedMouseButtons == 1 else { return }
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
        else { return }
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(view.bounds, contents: NSWorkspace.shared.icon(forFile: file.path))
        dragged = file
        dragging = self
        view.beginDraggingSession(with: [item], event: event, source: self)
    }

    /// Not `.copy` or `.delete`: a folder dropped on the desktop or Trash must stay where it is.
    func draggingSession(
        _: NSDraggingSession, sourceOperationMaskFor _: NSDraggingContext
    ) -> NSDragOperation { .generic }

    func draggingSession(_ session: NSDraggingSession, movedTo point: NSPoint) {
        session.animatesToStartingPositionsOnCancelOrFail = !DockInspector.isNear(point)
    }

    func draggingSession(
        _: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation
    ) {
        // With the button still down, Esc ended the drag.
        if operation.isEmpty, NSEvent.pressedMouseButtons == 0, let dragged,
            let icon = DockInspector.items().first(where: { $0.frame.contains(point) }),
            icon.url.path != dragged.standardizedFileURL.path
        {
            onDrop(dragged, icon.url)
        }
        dragged = nil
        origin?.orderOut(nil)
        origin = nil
        dragging = nil
    }
}
