import AppKit
import NestCore

/// Notices when an app is dropped on a Dock icon. Mouse only; keeps nothing after a drag.
final class DragWatcher {
    /// Lets the Dock finish its own drop before the merge is reported.
    private static let settleDelay: Duration = .seconds(0.5)
    /// Taller than the largest magnified icon, so drags elsewhere never read the Dock.
    private static let dockReach: CGFloat = 200

    private let onDrop: (_ dragged: URL, _ target: URL) -> Void
    private let pasteboard = NSPasteboard(name: .drag)
    private let hint = MergeHint()
    private var monitor: Any?

    // The current drag.
    private var pasteboardCount = 0
    private var dragged: URL?
    private var tracker: DragTracker?
    private var poll: Timer?
    /// The Dock takes a dragged icon out of its list. Seeing it back means Esc cancelled the drag.
    private var leftDock = false

    init(onDrop: @escaping (_ dragged: URL, _ target: URL) -> Void) {
        self.onDrop = onDrop
    }

    /// Does nothing without permission to read the Dock.
    func start() {
        guard monitor == nil, DockInspector.isTrusted else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            self?.handle(event)
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        reset()
    }

    /// Shows the system prompt that leads to the right page in System Settings.
    static func requestPermission() {
        // Literal value of kAXTrustedCheckOptionPrompt, a global var Swift 6 rejects.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            reset()
            pasteboardCount = pasteboard.changeCount
            let point = NSEvent.mouseLocation
            if isNearDock(point) {
                dragged = DockInspector.items().first { $0.frame.contains(point) }?.url
            }
        case .leftMouseDragged:
            guard poll == nil else { return }
            // A pointer at rest sends no events, so ask for its position instead.
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.follow() }
            }
            RunLoop.main.add(timer, forMode: .common)
            poll = timer
        case .leftMouseUp:
            finish(optionHeld: event.modifierFlags.contains(.option))
        default:
            break
        }
    }

    private func follow() {
        if dragged == nil, pasteboard.changeCount != pasteboardCount {
            // An empty pasteboard is still being filled: look again next time.
            guard pasteboard.types?.isEmpty == false else { return }
            pasteboardCount = pasteboard.changeCount
            dragged = draggedApp()
        }
        guard let dragged else { return }
        let point = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime
        var items: [DockItem] = []
        if isNearDock(point) {
            items = DockInspector.items()
            let listed = items.contains { $0.url == dragged }
            if leftDock && listed { return reset() }
            if !listed && !items.isEmpty { leftDock = true }
        }
        var tracker = tracker ?? DragTracker(dragged: dragged)
        tracker.update(point: point, time: now, items: items)
        self.tracker = tracker
        // The tracker keeps the frame from when the pointer came in; the icon has since moved.
        let target = tracker.target(at: now, optionHeld: optionHeld)
        hint.show(target.map { old in items.first { $0.url == old.url } ?? old }, with: dragged)
    }

    private var optionHeld: Bool { NSEvent.modifierFlags.contains(.option) }

    private func finish(optionHeld: Bool) {
        defer { reset() }
        guard poll != nil, let dragged,
            let target = tracker?.target(
                at: ProcessInfo.processInfo.systemUptime, optionHeld: optionHeld)
        else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard let self, monitor != nil else { return }
            onDrop(dragged, target.url)
        }
    }

    private func draggedApp() -> URL? {
        let urls =
            pasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        // Several files at once is not "one app dropped on another".
        guard let urls, urls.count == 1 else { return nil }
        return AppRef(url: urls[0]) == nil ? nil : urls[0].standardizedFileURL
    }

    private func reset() {
        poll?.invalidate()
        poll = nil
        dragged = nil
        tracker = nil
        leftDock = false
        hint.hide()
    }

    private func isNearDock(_ point: CGPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) })
        else { return false }
        return switch DockInspector.edge {
        case .left: point.x - screen.frame.minX < Self.dockReach
        case .right: screen.frame.maxX - point.x < Self.dockReach
        default: point.y - screen.frame.minY < Self.dockReach
        }
    }
}
