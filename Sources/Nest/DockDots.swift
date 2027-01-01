import AppKit
import Combine
import NestCore

/// Green dots on the closed folders in the Dock, on the apps in them that are open.
/// Drawn over the icons: a new icon would need the Dock to restart.
final class DockDots {
    private final class Dots {
        let panel: NSPanel
        let tracker = DockInspector.Tracker()
        var places: [CGRect] = []
        var layers: [CALayer] = []
        var icon: CGRect?
        var wasCovered = false

        init(_ panel: NSPanel) { self.panel = panel }
    }

    private let coordinator: Coordinator
    private let session: DockSession
    private var folders: [UUID: Dots] = [:]
    private var running: AnyCancellable?
    private var screens: AnyCancellable?
    private var timer: Timer?
    private var link: CADisplayLink?
    /// Follows the Dock on every frame until then: while it moves, or may because of the pointer.
    private var awakeUntil = Date.distantPast

    init(coordinator: Coordinator, session: DockSession) {
        self.coordinator = coordinator
        self.session = session
    }

    func start() {
        running = NSWorkspace.shared.publisher(for: \.runningApplications).sink { [weak self] _ in
            // KVO may call from elsewhere.
            Task { @MainActor in self?.update() }
        }
        Task { [weak self, coordinator] in
            for await _ in Observations({ coordinator.folders }) { self?.update() }
        }
        // The link stops for good with its screen; `look` makes a new one.
        screens = NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification
        ).sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.link?.invalidate()
                self?.link = nil
            }
        }
        // Nothing tells when icons come, go or are dragged, and a late dot is easy to see.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func look() {
        guard link == nil, !folders.isEmpty else { return }
        if DockInspector.isNear(NSEvent.mouseLocation) { wake() }
        follow()
    }

    private func wake() {
        // Long enough for the Dock to start to shrink or hide once the pointer is gone.
        awakeUntil = .now + 1
        if link == nil {
            link = NSScreen.main?.displayLink(target: self, selector: #selector(follow))
            link?.add(to: .main, forMode: .common)
        }
    }

    private func update() {
        let apps = NSWorkspace.shared.runningApplications
        let open = Set(
            apps.flatMap { [$0.bundleURL?.standardizedFileURL.path, $0.bundleIdentifier] }
                .compactMap(\.self))
        var old = folders
        folders = [:]
        for folder in coordinator.folders {
            // As the icon has them, which leaves out missing apps.
            let shown = folder.apps.filter { $0.resolvedURL() != nil }
            let places = FolderIcon.dots(
                open: shown.map { $0.isOpen(in: open) }, style: folder.style)
            guard !places.isEmpty else { continue }
            let dots = old.removeValue(forKey: folder.id) ?? Dots(Self.makePanel())
            if dots.places != places { show(places, in: dots) }
            folders[folder.id] = dots
        }
        for gone in old.values { gone.panel.orderOut(nil) }
        if !folders.isEmpty { wake() }
    }

    private func show(_ places: [CGRect], in dots: Dots) {
        dots.places = places
        for layer in dots.layers { layer.removeFromSuperlayer() }
        dots.layers = places.map { _ in
            let layer = CALayer()
            layer.backgroundColor = NSColor.systemGreen.cgColor
            // Stands out on green icons too.
            layer.borderColor = CGColor(gray: 0, alpha: 0.75)
            dots.panel.contentView?.layer?.addSublayer(layer)
            return layer
        }
        // Lays the dots out anew.
        dots.icon = nil
    }

    @objc private func follow() {
        if awakeUntil < .now {
            link?.invalidate()
            link = nil
        }
        for (id, dots) in folders {
            guard let folder = coordinator.folder(id),
                let item = dots.tracker.frame(of: session.tile(of: folder))
            else {
                dots.panel.orderOut(nil)
                continue
            }
            let icon = DockCover.icon(in: item)
            if dots.icon != icon {
                dots.icon = icon
                wake()
                place(dots, on: icon)
            }
            // A cover that came later is in front of the dots.
            let isCovered = session.isCovered(id)
            if !dots.panel.isVisible || isCovered != dots.wasCovered {
                dots.panel.orderFrontRegardless()
            }
            dots.wasCovered = isCovered
        }
    }

    private func place(_ dots: Dots, on icon: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dots.panel.setFrame(icon, display: false)
        for (layer, place) in zip(dots.layers, dots.places) {
            layer.frame = CGRect(
                x: place.minX * icon.width, y: place.minY * icon.height,
                width: place.width * icon.width, height: place.height * icon.height)
            layer.cornerRadius = layer.frame.width / 2
            layer.borderWidth = layer.frame.width * 0.14
        }
        CATransaction.commit()
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        // Full-screen apps hide the Dock.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let view = NSView()
        view.wantsLayer = true
        panel.contentView = view
        return panel
    }
}
