import AppKit
import NestCore
import Observation

/// What the popup shows and how it reacts. Knows nothing about `Coordinator`, so sample data works.
/// Points are in the popup's own space: the screen, with a top-left origin.
@Observable
final class PopupModel {
    struct Actions {
        var launch: (URL) -> Void
        var remove: (AppRef) throws -> Void
        var rename: (String) throws -> Void
        /// `to` is the app's index after the move.
        var move: (_ from: Int, _ to: Int) throws -> Void
        var close: () -> Void
    }

    struct Drag {
        let app: AppRef
        /// From the pointer to the middle of the icon, so the icon does not jump when picked up.
        let grab: CGSize
        var location: CGPoint
        var target: Int
        var outside = false
        var dropped = false
    }

    static let perPage = 4
    static let width: CGFloat = 256
    static let cell = CGSize(width: 112, height: 100)
    static let icon: CGFloat = 64
    static let inset: CGFloat = 16
    static let header: CGFloat = 52
    nonisolated static let tail: CGFloat = 11
    nonisolated static let radius: CGFloat = 34

    let edge: DockEdge
    let actions: Actions
    private let load: () -> Folder?
    private(set) var anchor: CGRect
    private let screen: CGRect
    private let visible: CGRect

    var shown = false
    var page: Int? = 0
    var editing = false
    var naming = false
    var draft = ""
    private(set) var error: String?
    private(set) var drag: Drag?

    @ObservationIgnored private var pressStart: CGPoint?
    /// Set by Esc: the button is still down, so ignore it until the next press.
    @ObservationIgnored private var pressCancelled = false
    @ObservationIgnored private var holdTask: Task<Void, Never>?
    @ObservationIgnored private var turnTask: Task<Void, Never>?
    @ObservationIgnored private var turning = 0
    @ObservationIgnored private var icons: [AppRef: NSImage] = [:]

    /// `anchor`, `screen` and `visible` are in Cocoa coordinates. `load` is read on every render,
    /// so an observable source keeps the popup current.
    init(
        load: @escaping () -> Folder?, anchor: CGRect, screen: CGRect, visible: CGRect,
        edge: DockEdge, actions: Actions
    ) {
        self.load = load
        self.anchor = anchor
        self.screen = screen
        self.visible = visible
        self.edge = edge
        self.actions = actions
    }

    /// Keeps the popup on its icon while the Dock magnifies, slides or reorders. Holds still while
    /// the pointer is busy inside it.
    func follow(icon: CGRect) {
        guard drag == nil, pressStart == nil else { return }
        let next = PopupPlacement.follow(anchor, icon: icon, screen: screen, edge: edge)
        if next != anchor { anchor = next }
    }

    // MARK: Contents

    var name: String { load()?.name ?? "" }
    var apps: [AppRef] { load()?.apps ?? [] }
    var pages: Int { max(1, (apps.count + Self.perPage - 1) / Self.perPage) }
    private var rows: Int { apps.count > 2 ? 2 : 1 }

    /// Where the app sits now, counting the drag in progress.
    func slot(of app: AppRef) -> Int {
        var order = apps
        if let drag, let from = order.firstIndex(of: drag.app) {
            order.remove(at: from)
            order.insert(drag.app, at: min(drag.target, order.count))
        }
        return order.firstIndex(of: app) ?? 0
    }

    /// The app's icon, or nil when the app is gone.
    func icon(of app: AppRef) -> NSImage? {
        if let icon = icons[app] { return icon }
        guard let url = app.resolvedURL() else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: Self.icon, height: Self.icon)
        icons[app] = icon
        return icon
    }

    // MARK: Layout

    /// The popup including its pointer.
    var frame: CGRect {
        let footer: CGFloat = (pages > 1 ? 24 : 10) + (error == nil ? 0 : 36)
        var size = CGSize(
            width: Self.width, height: Self.header + CGFloat(rows) * Self.cell.height + footer)
        if edge == .bottom || edge == .top {
            size.height += Self.tail
        } else {
            size.width += Self.tail
        }
        let origin = PopupPlacement.origin(
            anchor: anchor, popup: size, screen: visible, edge: edge)
        return CGRect(
            x: origin.x - screen.minX, y: screen.maxY - origin.y - size.height,
            width: size.width, height: size.height)
    }

    /// The popup without its pointer.
    var body: CGRect {
        var body = frame
        switch edge {
        case .bottom: body.size.height -= Self.tail
        case .left:
            body.origin.x += Self.tail
            body.size.width -= Self.tail
        case .right: body.size.width -= Self.tail
        case .top:
            body.origin.y += Self.tail
            body.size.height -= Self.tail
        }
        return body
    }

    /// The middle of the Dock icon.
    var anchorPoint: CGPoint { CGPoint(x: anchor.midX - screen.minX, y: screen.maxY - anchor.midY) }

    /// Middle of a slot's icon, measured from the top-left of the first page.
    static func iconCenter(_ slot: Int) -> CGPoint {
        let onPage = slot % perPage
        return CGPoint(
            x: CGFloat(slot / perPage) * width + inset + (CGFloat(onPage % 2) + 0.5) * cell.width,
            y: CGFloat(onPage / 2) * cell.height + 4 + icon / 2)
    }

    private func screenCenter(_ slot: Int) -> CGPoint {
        let center = Self.iconCenter(slot)
        return CGPoint(
            x: body.minX + center.x - CGFloat(page ?? 0) * Self.width,
            y: body.minY + Self.header + center.y)
    }

    private func slot(at point: CGPoint) -> Int {
        let column = point.x < body.midX ? 0 : 1
        let row = point.y < body.minY + Self.header + Self.cell.height ? 0 : 1
        return min((page ?? 0) * Self.perPage + row * 2 + column, apps.count - 1)
    }

    // MARK: Click, hold and drag

    func launch(_ app: AppRef) {
        guard !editing, commitName(), let url = app.resolvedURL() else { return }
        actions.launch(url)
        actions.close()
    }

    func pressMoved(_ app: AppRef, from start: CGPoint, to point: CGPoint) {
        if pressStart != start {
            finishDrop()
            pressStart = start
            pressCancelled = false
            holdTask?.cancel()
            holdTask = Task {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled, commitName() { editing = true }
            }
        }
        let moved = hypot(point.x - start.x, point.y - start.y) > 5
        guard editing else {
            if moved { holdTask?.cancel() }
            return
        }
        if drag == nil {
            guard moved, !pressCancelled, apps.contains(app) else { return }
            let center = screenCenter(slot(of: app))
            drag = Drag(
                app: app, grab: CGSize(width: center.x - start.x, height: center.y - start.y),
                location: center, target: slot(of: app))
        }
        guard drag?.dropped == false else { return }
        drag?.location = point
        aim()
    }

    func pressEnded() {
        holdTask?.cancel()
        pressStart = nil
        turn(0)
        guard let drag else { return }
        if drag.outside {
            self.drag = nil
            remove(drag.app)
        } else {
            self.drag?.dropped = true
        }
    }

    /// Where the dragged icon is drawn: under the pointer, or in its new slot once dropped.
    var dragCenter: CGPoint {
        guard let drag else { return .zero }
        if drag.dropped { return screenCenter(drag.target) }
        return CGPoint(
            x: drag.location.x + drag.grab.width, y: drag.location.y + drag.grab.height)
    }

    /// Saves a drop. Runs after the icon settles, because saving may restart the Dock.
    func finishDrop() {
        guard let drag, drag.dropped else { return }
        self.drag = nil
        guard let from = apps.firstIndex(of: drag.app), from != drag.target else { return }
        attempt("Couldn’t move \(drag.app.name).") { try actions.move(from, drag.target) }
    }

    private func aim() {
        guard let point = drag?.location else { return }
        let outside = !frame.contains(point)
        drag?.outside = outside
        guard !outside else { return turn(0) }
        drag?.target = slot(at: point)
        turn(point.x < body.minX + 24 ? -1 : point.x > body.maxX - 24 ? 1 : 0)
    }

    /// Turns pages for as long as the icon is held at an edge.
    private func turn(_ direction: Int) {
        guard direction != turning else { return }
        turning = direction
        turnTask?.cancel()
        guard direction != 0 else { return }
        turnTask = Task {
            while true {
                try? await Task.sleep(for: .milliseconds(700))
                let next = (page ?? 0) + direction
                guard !Task.isCancelled, (0..<pages).contains(next) else { return }
                page = next
                aim()
            }
        }
    }

    // MARK: Changes

    func remove(_ app: AppRef) {
        attempt("Couldn’t remove \(app.name).") { try actions.remove(app) }
        page = min(page ?? 0, pages - 1)
        if load() == nil { actions.close() }
    }

    func startNaming() {
        draft = name
        naming = true
    }

    /// Saves the typed name; an empty one keeps the old name. False when saving failed.
    @discardableResult
    func commitName() -> Bool {
        guard naming else { return true }
        naming = false
        let new = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != name else { return true }
        return attempt("Couldn’t rename the folder.") { try actions.rename(new) }
    }

    /// Esc undoes one thing at a time: a drag, typing, edit mode, then the popup itself.
    func escape() {
        if drag != nil {
            drag = nil
            pressCancelled = true
            turn(0)
        } else if naming {
            naming = false
        } else if editing {
            editing = false
        } else {
            actions.close()
        }
    }

    /// A click on empty glass.
    func clickedBackground() {
        if naming { commitName() } else { editing = false }
    }

    @discardableResult
    private func attempt(_ failure: String, _ change: () throws -> Void) -> Bool {
        do {
            try change()
            error = nil
            return true
        } catch {
            let detail = (error as? LocalizedError)?.errorDescription
            let message = detail.map { "\(failure) \($0)" } ?? failure
            self.error = message
            NSAccessibility.post(
                element: NSApp as Any, notification: .announcementRequested,
                userInfo: [
                    .announcement: message,
                    .priority: NSAccessibilityPriorityLevel.high.rawValue,
                ])
            return false
        }
    }
}
