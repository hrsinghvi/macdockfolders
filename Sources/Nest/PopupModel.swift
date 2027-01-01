import AppKit
import NestCore
import Observation

/// Sizes that follow from the folder's style. Points are measured from the top-left of a page.
nonisolated struct PopupLayout: Equatable {
    static let inset: CGFloat = 16
    static let header: CGFloat = 52
    static let tail: CGFloat = 11
    static let radius: CGFloat = 34

    /// Apps per row and rows per page.
    let grid: Int
    let icon: CGFloat
    let showsNames: Bool

    /// Takes smaller icons than asked for when a full page would not fit in `room`.
    init(_ style: FolderStyle, room: CGSize? = nil) {
        let sizes: [FolderStyle.IconSize: CGFloat] = [.small: 48, .medium: 64, .large: 80]
        let wanted = sizes[style.iconSize]!
        let choices = sizes.values.filter { $0 <= wanted }.sorted(by: >)
            .map { PopupLayout(grid: style.grid, icon: $0, showsNames: style.showsNames) }
        self =
            choices.first {
                guard let room else { return true }
                let full = $0.size(apps: .max)
                return full.width <= room.width && full.height <= room.height
            } ?? choices.last!
    }

    private init(grid: Int, icon: CGFloat, showsNames: Bool) {
        (self.grid, self.icon, self.showsNames) = (grid, icon, showsNames)
    }

    var cell: CGSize {
        showsNames
            ? CGSize(width: icon + 48, height: icon + 36)
            : CGSize(width: icon + 24, height: icon + 20)
    }
    var width: CGFloat { CGFloat(grid) * cell.width + 2 * Self.inset }
    var perPage: Int { grid * grid }

    func pages(_ apps: Int) -> Int { max(1, (apps - 1) / perPage + 1) }

    /// Only as many as the first page needs.
    func rows(_ apps: Int) -> Int { min(grid, max(1, (apps - 1) / grid + 1)) }

    /// The popup without its pointer.
    func size(apps: Int) -> CGSize {
        CGSize(
            width: width,
            height: Self.header + CGFloat(rows(apps)) * cell.height + (pages(apps) > 1 ? 24 : 10))
    }

    /// Middle of a slot's icon, measured from the first page.
    func iconCenter(_ slot: Int) -> CGPoint {
        let onPage = slot % perPage
        return CGPoint(
            x: CGFloat(slot / perPage) * width + Self.inset
                + (CGFloat(onPage % grid) + 0.5) * cell.width,
            y: CGFloat(onPage / grid) * cell.height + 4 + icon / 2)
    }

    /// The nearest slot, counted from the start of the page.
    func slot(at point: CGPoint) -> Int {
        func index(_ distance: CGFloat) -> Int { min(max(Int(distance), 0), grid - 1) }
        return index(point.y / cell.height) * grid + index((point.x - Self.inset) / cell.width)
    }
}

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
        /// Takes over dragging an app that left the popup, and reports where it is on the screen
        /// and when it is dropped.
        /// Without it, or when it returns false, dropping an app outside removes it.
        var dragOut:
            (
                (
                    AppRef, _ moved: @escaping (CGPoint) -> Void,
                    _ finished: @escaping ((any Error)?) -> Void
                ) -> Bool
            )?
        var close: () -> Void
        /// Nil hides the command.
        var openAll: (() -> Void)?
    }

    struct Drag {
        let app: AppRef
        /// From the pointer to the middle of the icon, so the icon does not jump when picked up.
        var grab: CGSize
        var location: CGPoint
        var target: Int
        var outside = false
        /// Left the popup, so a drag that the Dock takes part in has it, until it is dropped.
        var handedOver = false
        /// macOS draws the icon.
        var drawnByDrag = false
        var dropped = false
    }

    /// Nil when there is no icon to point at.
    let edge: DockEdge?
    /// Whether this is part of a window, which it then fills, and only shows the folder.
    let inWindow: Bool
    let actions: Actions
    private let load: () -> Folder?
    private(set) var anchor: CGRect
    private let screen: CGRect
    private let visible: CGRect
    /// What the Dock leaves for the popup.
    private let room: CGSize?
    /// For the moment it takes to close once the folder is gone.
    private var last: Folder?

    var shown = false
    /// The app that was just opened, and where its icon was.
    private(set) var launching: AppRef?
    private(set) var launchPoint = CGPoint.zero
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
    /// For tests, which would otherwise depend on the real mouse.
    @ObservationIgnored var isButtonDown = { NSEvent.pressedMouseButtons != 0 }
    @ObservationIgnored private var icons: [AppRef: NSImage] = [:]

    /// `anchor`, `screen` and `visible` are in Cocoa coordinates. `load` is read on every render,
    /// so an observable source keeps the popup current.
    init(
        load: @escaping () -> Folder?, anchor: CGRect, screen: CGRect, visible: CGRect,
        edge: DockEdge?, actions: Actions
    ) {
        self.load = load
        self.anchor = anchor
        self.screen = screen
        self.visible = visible
        self.edge = edge
        self.actions = actions
        inWindow = false
        last = load()
        room = Self.room(anchor: anchor, visible: visible, edge: edge)
    }

    /// Part of a window. Points are then measured from the popup's own top-left corner.
    init(load: @escaping () -> Folder?, actions: Actions) {
        self.load = load
        self.actions = actions
        (anchor, screen, visible) = (.zero, .zero, .zero)
        edge = nil
        inWindow = true
        shown = true
        last = load()
        room = nil
    }

    /// How big the popup can be without covering the icon.
    private static func room(anchor: CGRect, visible: CGRect, edge: DockEdge?) -> CGSize {
        // The gaps `PopupPlacement` keeps on both sides.
        var room = visible.insetBy(dx: 6, dy: 6).size
        switch edge {
        case nil: break
        case .bottom: room.height = visible.maxY - anchor.maxY - 12 - PopupLayout.tail
        case .top: room.height = anchor.minY - visible.minY - 12 - PopupLayout.tail
        case .left: room.width = visible.maxX - anchor.maxX - 12 - PopupLayout.tail
        case .right: room.width = anchor.minX - visible.minX - 12 - PopupLayout.tail
        }
        return room
    }

    /// Keeps the popup on its icon while the Dock magnifies, slides or reorders. Holds still while
    /// the pointer is busy inside it.
    func follow(icon: CGRect) {
        guard let edge, drag == nil || drag?.handedOver == true, pressStart == nil else { return }
        let next = PopupPlacement.follow(anchor, icon: icon, screen: screen, edge: edge)
        if next != anchor { anchor = next }
    }

    // MARK: Contents

    private var folder: Folder? { load() ?? last }
    var name: String { folder?.name ?? "" }
    /// Without an app that is being dragged somewhere else.
    var apps: [AppRef] {
        guard let drag, drag.handedOver, drag.outside else { return allApps }
        return allApps.filter { $0 != drag.app }
    }
    private var allApps: [AppRef] { folder?.apps ?? [] }
    var style: FolderStyle { folder?.style ?? FolderStyle() }
    var layout: PopupLayout { PopupLayout(style, room: room) }
    var pages: Int { layout.pages(apps.count) }
    var isEmpty: Bool { load()?.apps.isEmpty == true }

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
        let size = layout.icon
        if let icon = icons[app], icon.size.width == size { return icon }
        guard let url = app.resolvedURL() else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: size, height: size)
        icons[app] = icon
        return icon
    }

    // MARK: Layout

    /// The popup including its pointer.
    var frame: CGRect { frame(apps: apps.count) }

    private func frame(apps: Int) -> CGRect {
        var size = layout.size(apps: apps)
        if error != nil { size.height += 36 }
        if inWindow { return CGRect(origin: .zero, size: size) }
        guard let edge else {
            return CGRect(
                x: visible.midX - size.width / 2 - screen.minX,
                y: screen.maxY - visible.midY - size.height / 2,
                width: size.width, height: size.height)
        }
        if edge == .bottom || edge == .top {
            size.height += PopupLayout.tail
        } else {
            size.width += PopupLayout.tail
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
        case nil: break
        case .bottom: body.size.height -= PopupLayout.tail
        case .left:
            body.origin.x += PopupLayout.tail
            body.size.width -= PopupLayout.tail
        case .right: body.size.width -= PopupLayout.tail
        case .top:
            body.origin.y += PopupLayout.tail
            body.size.height -= PopupLayout.tail
        }
        return body
    }

    /// How small the popup gets when closed: as small as the icon it goes into.
    var closedScale: CGFloat {
        edge == nil ? 0.85 : max(0.1, min(anchor.width, anchor.height) / max(frame.width, 1))
    }

    /// The middle of the Dock icon.
    var anchorPoint: CGPoint { CGPoint(x: anchor.midX - screen.minX, y: screen.maxY - anchor.midY) }

    private func screenCenter(_ slot: Int) -> CGPoint {
        let center = layout.iconCenter(slot)
        return CGPoint(
            x: body.minX + center.x - CGFloat(page ?? 0) * layout.width,
            y: body.minY + PopupLayout.header + center.y)
    }

    private func slot(at point: CGPoint) -> Int {
        let onPage = layout.slot(
            at: CGPoint(x: point.x - body.minX, y: point.y - body.minY - PopupLayout.header))
        return min((page ?? 0) * layout.perPage + onPage, apps.count - 1)
    }

    // MARK: Click, hold and drag

    func launch(_ app: AppRef) {
        guard !editing, drag == nil, commitName(), let url = app.resolvedURL() else { return }
        actions.launch(url)
        launchPoint = screenCenter(slot(of: app))
        launching = app
        actions.close()
    }

    /// Opened again before it was quite closed.
    func reopen() {
        launching = nil
        editing = false
        shown = true
    }

    func openAll() {
        guard commitName() else { return }
        // First, or the popup would cover the question whether to open that many.
        actions.close()
        actions.openAll?()
    }

    func pressMoved(_ app: AppRef, from start: CGPoint, to point: CGPoint) {
        if drag?.handedOver == true { return }
        if pressStart != start {
            finishDrop()
            pressStart = start
            pressCancelled = false
            holdTask?.cancel()
            holdTask = Task {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled, !inWindow, commitName() { editing = true }
            }
        }
        // A click may slip a little.
        let slack: CGFloat = editing || inWindow ? 5 : 9
        let moved = hypot(point.x - start.x, point.y - start.y) > slack
        if moved { holdTask?.cancel() }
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
        guard let drag, !drag.handedOver else { return }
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
        // In a window there is room around the popup to be a little careless.
        let edge = inWindow ? frame.insetBy(dx: -80, dy: -80) : frame
        let outside = drag?.handedOver == true ? false : !edge.contains(point)
        drag?.outside = outside
        guard !outside else {
            turn(0)
            return leave()
        }
        // First: it reads the drag itself.
        let target = slot(at: point)
        drag?.target = target
        turn(point.x < body.minX + 24 ? -1 : point.x > body.maxX - 24 ? 1 : 0)
    }

    /// Hands the icon over to a drag that the Dock takes part in.
    private func leave() {
        last = load()
        guard let app = drag?.app,
            actions.dragOut?(
                app, { [weak self] in self?.carry(to: $0) }, { [weak self] in self?.land($0) })
                == true
        else { return }
        drag?.handedOver = true
        drag?.target = home(of: app)
        pressCancelled = true
        clampPage()
    }

    private func home(of app: AppRef) -> Int { allApps.firstIndex(of: app) ?? 0 }

    /// The handed over icon moved, in Cocoa coordinates. Over the popup the apps make room again.
    private func carry(to point: CGPoint) {
        guard let app = drag?.app, drag?.handedOver == true else { return }
        drag?.drawnByDrag = true
        // From here on in the middle of the pointer, as macOS draws it.
        drag?.grab = .zero
        guard !inWindow else { return }
        let point = CGPoint(x: point.x - screen.minX, y: screen.maxY - point.y)
        drag?.location = point
        // As big as with the app, so the popup doesn't flicker between its two sizes.
        let outside = !frame(apps: allApps.count).contains(point)
        if drag?.outside != outside { drag?.outside = outside }
        if outside {
            drag?.target = home(of: app)
            turn(0)
            clampPage()
        } else {
            aim()
        }
    }

    /// The handed over icon was dropped. If the app is still here, it goes to its slot.
    private func land(_ failure: (any Error)?) {
        turn(0)
        // With the button still down, Esc ended the drag.
        let cancelled = isButtonDown()
        if load() == nil, let app = drag?.app { last?.apps.removeAll { $0 == app } }
        if let app = drag?.app, let home = allApps.firstIndex(of: app), !inWindow {
            if cancelled { drag?.target = home }
            drag?.handedOver = false
            drag?.drawnByDrag = false
            drag?.outside = false
            drag?.dropped = true
        } else {
            drag = nil
        }
        if let failure { attempt("Couldn’t move the app.") { throw failure } }
        clampPage()
        if load() == nil { actions.close() }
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
        last = load()
        last?.apps.removeAll { $0 == app }
        attempt("Couldn’t remove \(app.name).") { try actions.remove(app) }
        clampPage()
        if load() == nil { actions.close() }
    }

    /// Back to the last page when there are fewer than before.
    func clampPage() { page = min(page ?? 0, pages - 1) }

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
        if drag?.handedOver == true { return }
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
