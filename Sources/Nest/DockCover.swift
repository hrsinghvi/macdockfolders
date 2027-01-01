import AppKit
import NestCore

/// A folder icon drawn over a Dock icon. It forms under the pointer once letting go would merge, as
/// on iPhone, and then stands in for the real icon until the Dock has it.
/// Sits above the Dock and below the icon being dragged.
///
/// Animated by Core Animation, outside this process, so building a folder can't make it stutter.
final class DockCover: NSObject {
    /// The panel is larger than the icon by this much, so the preview can grow.
    private static let room: CGFloat = 1.6

    private let preview: (_ target: URL, _ dragged: URL) -> NSImage
    private let layer = CALayer()
    /// Blurs the icon underneath, which would show through the glass.
    private let backdrop = NSVisualEffectView()
    private var panel: NSPanel?
    private var link: CADisplayLink?
    private var tracker = DockInspector.Tracker()
    /// What the prepared image shows.
    private var prepared: (target: URL, dragged: URL)?
    private var target: URL?
    /// The icon the panel sits on. Outlives `target` by the fade.
    private var tracked: URL?

    init(preview: @escaping (_ target: URL, _ dragged: URL) -> NSImage = { _, _ in NSImage() }) {
        self.preview = preview
    }

    /// Covers an icon at once.
    func cover(_ icon: URL, with image: NSImage) {
        guard let frame = DockInspector.Tracker().frame(of: icon) else { return }
        if panel == nil { panel = makePanel() }
        track(icon)
        place(frame)
        update(image)
        backdrop.isHidden = false
        panel?.orderFrontRegardless()
        animate(scale: 1, opacity: 1, duration: 0.15, bounce: 0)
    }

    func update(_ image: NSImage) {
        layer.contents = image
    }

    /// Draws the preview ahead of time: loading icons is too slow for the moment it appears.
    func prepare(_ target: URL, with dragged: URL) {
        guard prepared?.target != target || prepared?.dragged != dragged else { return }
        prepared = (target, dragged)
        if panel == nil { panel = makePanel() }
        guard self.target == nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAllAnimations()
        layer.opacity = 0
        layer.setValue(0.8, forKeyPath: "transform.scale")
        layer.contents = preview(target, dragged)
        CATransaction.commit()
    }

    func show(_ item: DockItem?, with dragged: URL) {
        guard let item else { return hide() }
        guard target != item.url else { return }
        if target != nil {
            remove()
            // `prepare` didn't draw while this was still showing another icon.
            prepared = nil
        }
        prepare(item.url, with: dragged)
        track(item.url)
        place(item.frame)
        panel?.orderFrontRegardless()
        animate(scale: 1.3, opacity: 1, duration: 0.25, bounce: 0.3)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// The drop: shrinks to the size of the folder that is about to replace it.
    func settle() {
        animate(scale: 1, opacity: 1, duration: 0.25, bounce: 0.2)
        backdrop.isHidden = false
    }

    /// Hands over to the real folder, which is in the Dock now.
    func finish(on folder: URL) {
        track(folder)
        follow()
        fade(scale: 1)
    }

    func hide() { fade(scale: 0.8) }

    private func fade(scale: CGFloat) {
        guard target != nil else { return }
        target = nil
        prepared = nil
        backdrop.isHidden = true
        animate(scale: scale, opacity: 0, duration: 0.15, bounce: 0)
        Task {
            try? await Task.sleep(for: .milliseconds(160))
            if target == nil { remove() }
        }
    }

    private func remove() {
        target = nil
        link?.invalidate()
        link = nil
        panel?.orderOut(nil)
    }

    private func track(_ url: URL) {
        target = url
        tracker = DockInspector.Tracker()
        tracked = url
        guard link == nil, let panel else { return }
        link = panel.displayLink(target: self, selector: #selector(follow))
        link?.add(to: .main, forMode: .common)
    }

    /// Holds still while the Dock restarts: there is no icon to follow.
    @objc private func follow() {
        if let tracked, let frame = tracker.frame(of: tracked) { place(frame) }
    }

    /// The icon sits in the middle of its Dock item, a little smaller than the item is wide.
    static func icon(in item: CGRect) -> CGRect {
        let side = min(item.width, item.height) - 4
        return CGRect(
            x: item.midX - side / 2, y: item.midY - side / 2, width: side, height: side)
    }

    private func place(_ item: CGRect) {
        let icon = Self.icon(in: item)
        let side = icon.width
        let margin = side * (Self.room - 1) / 2
        let frame = icon.insetBy(dx: -margin, dy: -margin)
        guard let panel, panel.frame != frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(frame, display: false)
        layer.bounds = CGRect(origin: .zero, size: icon.size)
        layer.position = CGPoint(x: frame.width / 2, y: frame.height / 2)
        // The tile fills 824 of an icon's 1024 points.
        let tile = side * 824 / 1024
        backdrop.frame = CGRect(
            x: (frame.width - tile) / 2, y: (frame.height - tile) / 2, width: tile, height: tile)
        backdrop.maskImage = Self.mask(tile)
        CATransaction.commit()
    }

    private static func mask(_ side: CGFloat) -> NSImage {
        NSImage(size: CGSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(
                roundedRect: rect, xRadius: side * 212 / 824, yRadius: side * 212 / 824
            ).fill()
            return true
        }
    }

    private func animate(scale: CGFloat, opacity: Float, duration: TimeInterval, bounce: CGFloat) {
        let shown = layer.presentation() ?? layer
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let grow = CASpringAnimation(perceptualDuration: duration, bounce: bounce)
        grow.keyPath = "transform.scale"
        grow.fromValue = reduceMotion ? scale : shown.value(forKeyPath: "transform.scale")
        grow.duration = grow.settlingDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = shown.opacity
        fade.duration = min(duration, 0.15)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(scale, forKeyPath: "transform.scale")
        layer.opacity = opacity
        layer.add(grow, forKey: "scale")
        layer.add(fade, forKey: "opacity")
        CATransaction.commit()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 160, height: 160),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.isHidden = true
        view.addSubview(backdrop)
        let front = NSView()
        front.wantsLayer = true
        front.autoresizingMask = [.width, .height]
        view.addSubview(front)
        front.layer?.addSublayer(layer)
        layer.contentsGravity = .resizeAspect
        layer.minificationFilter = .trilinear
        panel.contentView = view
        return panel
    }
}
