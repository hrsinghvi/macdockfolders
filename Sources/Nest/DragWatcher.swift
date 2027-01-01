import AppKit
import NestCore

/// Notices when an app is dropped on a Dock icon. Mouse only; keeps nothing after a drag.
final class DragWatcher {
    /// Merges, and may keep the preview as the cover of the folder's icon.
    private let onDrop: (_ dragged: URL, _ target: URL, _ preview: DockCover) -> Void
    private let preview: (_ target: URL, _ dragged: URL) -> NSImage
    private let pasteboard = NSPasteboard(name: .drag)
    /// A new one for each drag.
    private var hint: DockCover
    private var monitor: Any?

    // The current drag.
    private var pasteboardCount = 0
    private var dragged: URL?
    private var tracker: DragTracker?
    private var poll: Timer?
    /// The Dock takes a dragged icon out of its list. Seeing it back means Esc cancelled the drag.
    private var leftDock = false

    init(
        preview: @escaping (_ target: URL, _ dragged: URL) -> NSImage,
        onDrop: @escaping (_ dragged: URL, _ target: URL, _ preview: DockCover) -> Void
    ) {
        self.preview = preview
        hint = DockCover(preview: preview)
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
            if DockInspector.isNear(point) {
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
        // Folders can be moved around the Dock but not merged.
        guard let dragged, !dragged.path.hasPrefix(NestPaths.folderApps.path + "/") else { return }
        let point = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime
        var items: [DockItem] = []
        if DockInspector.isNear(point) {
            items = DockInspector.items()
            let listed = items.contains { $0.url == dragged }
            if leftDock && listed { return reset() }
            if !listed && !items.isEmpty { leftDock = true }
        }
        var tracker = tracker ?? DragTracker(dragged: dragged)
        tracker.update(point: point, time: now, items: items)
        self.tracker = tracker
        if let hovered = tracker.hovered { hint.prepare(hovered, with: dragged) }
        // The tracker keeps the frame from when the pointer came in; the icon has since moved.
        let target = tracker.target(at: now, optionHeld: optionHeld)
        hint.show(target.map { old in items.first { $0.url == old.url } ?? old }, with: dragged)
    }

    private var optionHeld: Bool { NSEvent.modifierFlags.contains(.option) }

    private func finish(optionHeld: Bool) {
        guard poll != nil, let dragged,
            let target = tracker?.target(
                at: ProcessInfo.processInfo.systemUptime, optionHeld: optionHeld)
        else { return reset() }
        hint.show(target, with: dragged)
        hint.settle()
        endDrag()
        let cover = hint
        hint = DockCover(preview: preview)
        // Next turn, so that the preview starts to settle before the folder is built.
        DispatchQueue.main.async { self.onDrop(dragged, target.url, cover) }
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
        endDrag()
        hint.hide()
    }

    private func endDrag() {
        poll?.invalidate()
        poll = nil
        dragged = nil
        tracker = nil
        leftDock = false
    }
}
