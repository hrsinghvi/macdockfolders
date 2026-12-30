import AppKit
import NestCore
import SwiftUI

/// Opens folder popups over the Dock.
final class PopupController {
    private struct Open {
        let id: UUID
        let anchor: CGRect
        let model: PopupModel
        let panel: PopupPanel
    }

    private let coordinator: Coordinator
    private var open: Open?
    private var monitors: [Any] = []
    /// The folder whose own Dock icon was just clicked to close it, and when.
    private var closedByIcon: (id: UUID, at: Date)?

    init(coordinator: Coordinator) {
        self.coordinator = coordinator
    }

    /// Opens the folder, or closes it when it is already open.
    func show(_ id: UUID, naming: Bool) {
        if open?.id == id { return dismiss() }
        // A click on the open folder's icon closes the popup on mouse down, before the folder app
        // asks to show it. That request means "close", so it must not open the popup again.
        let closed = closedByIcon
        closedByIcon = nil
        if !naming, let closed, closed.id == id, closed.at.timeIntervalSinceNow > -2 { return }
        close()
        guard let folder = coordinator.folder(id) else { return }

        let anchor = anchor(for: folder)
        guard let screen = Self.screen(nearest: anchor) else { return }
        let model = PopupModel(
            load: { [coordinator] in coordinator.folder(id) },
            anchor: anchor, screen: screen.frame, visible: screen.visibleFrame,
            edge: DockInspector.edge,
            actions: .init(
                launch: {
                    NSWorkspace.shared.openApplication(at: $0, configuration: .init())
                },
                remove: { [coordinator] in try coordinator.remove($0, from: id) },
                rename: { [coordinator] in try coordinator.rename(id, to: $0) },
                move: { [coordinator] in try coordinator.move(in: id, from: $0, to: $1) },
                close: { [weak self] in self?.close() }))

        let panel = PopupPanel(model: model, screen: screen)
        panel.title = folder.name
        open = Open(id: id, anchor: anchor, model: model, panel: panel)
        panel.makeKeyAndOrderFront(nil)
        watchClicks()
        // One turn later, so the hidden state is on screen for the spring to start from.
        DispatchQueue.main.async {
            model.shown = true
            if naming { model.startNaming() }
        }
    }

    func close() {
        guard let open else { return }
        self.open = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        open.model.finishDrop()
        open.model.commitName()
        open.model.shown = false
        open.panel.ignoresMouseEvents = true
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            open.panel.orderOut(nil)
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
        if event.type == .leftMouseDown, open.anchor.contains(NSEvent.mouseLocation) {
            closedByIcon = (open.id, .now)
        }
        dismiss()
    }

    /// The folder's Dock icon, or the pointer when Accessibility is off or the icon is not found.
    private func anchor(for folder: Folder) -> CGRect {
        let app = NestPaths.folderApps.appending(path: "\(folder.name).app").standardizedFileURL
        if let item = DockInspector.items().first(where: { $0.url.path == app.path }) {
            return item.frame
        }
        return CGRect(origin: NSEvent.mouseLocation, size: .zero).insetBy(dx: -24, dy: -24)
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
