import AppKit
import NestCore
import SwiftUI

extension View {
    /// Lets the view be dragged into the Dock as the folder.
    func draggableToDock(_ folder: Folder, coordinator: Coordinator) -> some View {
        background(FolderDragArea(id: folder.id, coordinator: coordinator))
    }
}

private struct FolderDragArea: NSViewRepresentable {
    let id: UUID
    let coordinator: Coordinator

    func makeNSView(context _: Context) -> FolderDragView {
        let view = FolderDragView()
        view.drag = DockDrag { [weak coordinator] file, icon in
            guard let coordinator, let folder = coordinator.folder(at: file) else { return }
            do { try coordinator.addToDock(folder.id, at: icon) } catch {
                NSApp.presentError(error)
            }
        }
        return view
    }

    func updateNSView(_ view: FolderDragView, context _: Context) {
        // By id: the row outlives changes to the folder.
        view.file = { [weak coordinator] in
            guard let coordinator, let folder = coordinator.folder(id), !folder.apps.isEmpty
            else { return nil }
            let app = coordinator.appURL(folder)
            return FileManager.default.fileExists(atPath: app.path) ? app : nil
        }
    }
}

/// Only watches the mouse, so clicks and list selection work as if it weren't there.
final class FolderDragView: NSView {
    var file: () -> URL? = { nil }
    var drag: DockDrag?
    private var monitor: Any?
    private var timer: Timer?
    private var press: (file: URL, at: CGPoint)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        timer?.invalidate()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.pressed(event)
            return event
        }
    }

    /// Whether a press is one that could become a drag of this view.
    func covers(_ event: NSEvent) -> Bool {
        event.window === window && !event.modifierFlags.contains(.control)
            && !isHiddenOrHasHiddenAncestor
            && visibleRect.contains(convert(event.locationInWindow, from: nil))
    }

    private func pressed(_ event: NSEvent) {
        timer?.invalidate()
        guard covers(event), let file = file() else { return }
        press = (file, NSEvent.mouseLocation)
        // Polled, not monitored: a list swallows the mouse's movement while the button is down.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func poll() {
        guard let press, NSEvent.pressedMouseButtons == 1 else {
            timer?.invalidate()
            return
        }
        let mouse = NSEvent.mouseLocation
        guard hypot(mouse.x - press.at.x, mouse.y - press.at.y) > 4 else { return }
        timer?.invalidate()
        begin(press.file)
    }

    private func begin(_ file: URL) {
        // Ends the list's own tracking, far from everything so nothing counts as clicked.
        if let window,
            let release = NSEvent.mouseEvent(
                with: .leftMouseUp, location: CGPoint(x: -10_000, y: -10_000), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        {
            NSApp.postEvent(release, atStart: true)
        }
        // As with menus, a drag that starts before tracking is over gets cancelled.
        let drag = drag
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            drag?.start(file)
        }
    }
}
