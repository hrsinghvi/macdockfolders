import AppKit
import NestCore

/// Notices when an app is dropped on a Dock icon. Mouse events only; keeps nothing after a drag.
final class DragWatcher {
    /// Lets the Dock save its own reorder before the drop is reported.
    private static let settleDelay: Duration = .seconds(0.5)
    /// Taller than the largest magnified icon, so clicks elsewhere never read the Dock.
    private static let dockReach: CGFloat = 160

    private let onDrop: (_ dragged: URL, _ target: URL) -> Void
    private let pasteboard = NSPasteboard(name: .drag)
    private var monitor: Any?

    // The current drag. `items` stays as first read, before the Dock slides icons aside.
    private var pasteboardCount = 0
    private var dragged: URL?
    private var items: [DockItem] = []
    private var samples: [DragSample] = []

    init(onDrop: @escaping (_ dragged: URL, _ target: URL) -> Void) {
        self.onDrop = onDrop
    }

    /// Does nothing without Accessibility permission.
    func start() {
        guard monitor == nil, DockInspector.isTrusted else { return }
        pasteboardCount = pasteboard.changeCount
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

    /// Shows the system prompt that leads to the Accessibility settings.
    static func requestPermission() {
        // Literal value of kAXTrustedCheckOptionPrompt, a global var Swift 6 rejects.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private func handle(_ event: NSEvent) {
        // Global events have no window, so this is already a screen position.
        let point = event.locationInWindow
        switch event.type {
        case .leftMouseDown:
            reset()
            pasteboardCount = pasteboard.changeCount
            if isNearDock(point), isDockVisible {
                items = DockInspector.items()
                dragged = items.first { $0.frame.contains(point) }?.url
            }
            record(event, at: point)
        case .leftMouseDragged:
            follow()
            record(event, at: point)
        case .leftMouseUp:
            follow()
            record(event, at: point)
            finish()
        default:
            break
        }
    }

    /// Picks up an app dragged from outside the Dock, and the Dock's frames for it.
    private func follow() {
        if dragged == nil, pasteboard.changeCount != pasteboardCount {
            // An empty pasteboard is still being filled: look again on the next event.
            guard pasteboard.types?.isEmpty == false else { return }
            pasteboardCount = pasteboard.changeCount
            dragged = draggedApp()
        }
        // An auto-hidden Dock has no usable frames until it has slid fully into view.
        if dragged != nil, items.isEmpty, isDockVisible {
            let found = DockInspector.items()
            if found.allSatisfy({ item in
                NSScreen.screens.contains { $0.frame.contains(item.frame) }
            }) {
                items = found
            }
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

    private func record(_ event: NSEvent, at point: CGPoint) {
        guard dragged != nil else { return }
        samples.append(
            DragSample(
                point: point, time: event.timestamp,
                optionHeld: event.modifierFlags.contains(.option)))
    }

    private func finish() {
        defer { reset() }
        guard let dragged,
            let target = DragDecision.mergeTarget(dragged: dragged, items: items, samples: samples)
        else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard let self, monitor != nil else { return }
            onDrop(dragged, target)
        }
    }

    private func reset() {
        dragged = nil
        items = []
        samples = []
    }

    private func isNearDock(_ point: CGPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) })
        else { return false }
        return switch DockInspector.edge {
        case .bottom: point.y - screen.frame.minY < Self.dockReach
        case .left: point.x - screen.frame.minX < Self.dockReach
        case .right: screen.frame.maxX - point.x < Self.dockReach
        }
    }

    /// False while the Dock is auto-hidden, when a click where its icons would be is not on them.
    private var isDockVisible: Bool {
        let dock = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.dock"
        ).first?.processIdentifier
        let windows =
            CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        return windows?.contains { $0[kCGWindowOwnerPID as String] as? pid_t == dock } ?? false
    }
}
