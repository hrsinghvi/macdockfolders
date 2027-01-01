import AppKit
import NestCore
import Testing

@testable import Nest

private func style(
    grid: Int = 2, size: FolderStyle.IconSize = .medium, names: Bool = true
) -> FolderStyle {
    var style = FolderStyle()
    (style.grid, style.iconSize, style.showsNames) = (grid, size, names)
    return style
}

private let styles = FolderStyle.grids.flatMap { grid in
    FolderStyle.IconSize.allCases.flatMap { size in
        [true, false].map { style(grid: grid, size: size, names: $0) }
    }
}

private func apps(_ count: Int) -> [AppRef] {
    let names = ["Calculator", "Maps", "Music", "Notes", "Calendar", "Mail", "Photos", "Clock"]
    return names.prefix(count).compactMap {
        AppRef(url: URL(filePath: "/System/Applications/\($0).app"))
    }
}

@MainActor private final class Box {
    var folder: Folder?
    var calls: [String] = []

    init(_ count: Int, _ style: FolderStyle = FolderStyle()) {
        folder = Folder(name: "Work", apps: apps(count), style: style)
    }

    var actions: PopupModel.Actions {
        .init(
            launch: { _ in self.calls.append("launch") },
            remove: { app in self.folder?.apps.removeAll { $0 == app } },
            rename: { _ in },
            move: { from, to in
                guard let app = self.folder?.apps.remove(at: from) else { return }
                self.folder?.apps.insert(app, at: to)
            },
            close: { self.calls.append("close") },
            openAll: { self.calls.append("openAll") })
    }

    var inWindow: PopupModel { PopupModel(load: { self.folder }, actions: actions) }

    func model(anchor: CGRect, screen: CGRect, edge: DockEdge?) -> PopupModel {
        PopupModel(
            load: { self.folder }, anchor: anchor, screen: screen, visible: screen, edge: edge,
            actions: actions)
    }
}

@Test func defaultLayoutIsUnchanged() {
    let layout = PopupLayout(FolderStyle())
    #expect(layout.size(apps: 1) == CGSize(width: 256, height: 162))
    #expect(layout.size(apps: 4) == CGSize(width: 256, height: 262))
    #expect(layout.size(apps: 5) == CGSize(width: 256, height: 276))
    #expect(layout.iconCenter(3) == CGPoint(x: 184, y: 136))
    #expect(layout.iconCenter(4) == CGPoint(x: 328, y: 36))
}

@Test(arguments: styles)
func everySlotIsFoundAtItsCenter(style: FolderStyle) {
    let layout = PopupLayout(style)
    for slot in 0..<layout.perPage * 3 {
        let center = layout.iconCenter(slot)
        let page = slot / layout.perPage
        let onPage = CGPoint(x: center.x - CGFloat(page) * layout.width, y: center.y)
        #expect(page * layout.perPage + layout.slot(at: onPage) == slot)
        #expect(onPage.x > 0 && onPage.x < layout.width)
    }
    #expect(layout.slot(at: CGPoint(x: -50, y: -50)) == 0)
    #expect(layout.slot(at: CGPoint(x: 2000, y: 2000)) == layout.perPage - 1)
}

@Test func pagesAndRowsFollowTheGrid() {
    for grid in FolderStyle.grids {
        let layout = PopupLayout(style(grid: grid))
        let page = grid * grid
        #expect([0, 1, page, page + 1, 2 * page + 1].map(layout.pages) == [1, 1, 1, 2, 3])
        #expect(
            [0, 1, grid, grid + 1, page, page + 1].map(layout.rows) == [1, 1, 1, 2, grid, grid])
    }
}

@MainActor @Test(arguments: [DockEdge.bottom, .left, .right, .top, nil])
func popupStaysOnASmallScreen(edge: DockEdge?) {
    let screen = CGRect(x: -1024, y: 100, width: 1024, height: 640)
    let anchor =
        switch edge {
        case .bottom, nil: CGRect(x: -100, y: 100, width: 80, height: 80)
        case .left: CGRect(x: -1024, y: 120, width: 80, height: 80)
        case .right: CGRect(x: -80, y: 120, width: 80, height: 80)
        case .top: CGRect(x: -100, y: 716, width: 30, height: 24)
        }
    for style in styles {
        let model = Box(8, style).model(anchor: anchor, screen: screen, edge: edge)
        let frame = model.frame
        #expect(CGRect(origin: .zero, size: screen.size).contains(frame), "\(style)")
        guard edge != nil else {
            #expect(frame.midX == 512 && frame.midY == 320)
            continue
        }
        let icon = CGRect(
            x: anchor.minX - screen.minX, y: screen.maxY - anchor.maxY, width: anchor.width,
            height: anchor.height)
        #expect(!frame.intersects(icon), "\(style)")
    }
}

@MainActor @Test(arguments: styles)
func draggingInAWindowReorders(style: FolderStyle) {
    let box = Box(4, style)
    let model = box.inWindow
    let before = apps(4)
    let layout = model.layout
    func point(_ slot: Int) -> CGPoint {
        let center = layout.iconCenter(slot)
        return CGPoint(x: center.x, y: center.y + PopupLayout.header)
    }
    model.pressMoved(before[0], from: point(0), to: point(0))
    model.pressMoved(before[0], from: point(0), to: point(3))
    #expect(model.slot(of: before[0]) == 3)
    model.pressEnded()
    #expect(model.dragCenter == point(3))
    model.finishDrop()
    #expect(box.folder?.apps == [before[1], before[2], before[3], before[0]])
}

@MainActor @Test func draggingOutOfAWindowRemoves() {
    let box = Box(3)
    let model = box.inWindow
    let app = apps(1)[0]
    let start = CGPoint(x: 72, y: 88)
    model.pressMoved(app, from: start, to: start)
    model.pressMoved(app, from: start, to: CGPoint(x: -140, y: 88))
    model.pressEnded()
    #expect(box.folder?.apps == Array(apps(3).dropFirst()))
}

@MainActor @Test func lastPageGoesAwayWithItsApps() {
    let box = Box(5)
    let model = box.inWindow
    model.page = 1
    model.remove(apps(5)[4])
    #expect(model.page == 0)
    for app in apps(4) { model.remove(app) }
    #expect(model.isEmpty && model.pages == 1)
}

@MainActor @Test func openAllClosesThePopupFirst() {
    let box = Box(2)
    box.inWindow.openAll()
    #expect(box.calls == ["close", "openAll"])
}

/// Out of the popup, back in and dropped there: the app ends up where it was let go.
@MainActor @Test func draggingBackIntoThePopupReorders() throws {
    let box = Box(3)
    var moved: ((CGPoint) -> Void)?
    var finished: (((any Error)?) -> Void)?
    var actions = box.actions
    actions.dragOut = {
        (moved, finished) = ($1, $2)
        return true
    }
    let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)
    let model = PopupModel(
        load: { box.folder }, anchor: CGRect(x: 800, y: 0, width: 80, height: 80), screen: screen,
        visible: screen, edge: .bottom, actions: actions)
    model.isButtonDown = { false }
    let all = apps(3)
    func slot(_ index: Int) -> CGPoint {
        let center = model.layout.iconCenter(index)
        return CGPoint(
            x: model.body.minX + center.x, y: model.body.minY + PopupLayout.header + center.y)
    }
    let (first, second) = (slot(0), slot(1))
    let away = CGPoint(x: 100, y: 100)
    func onScreen(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: 1000 - point.y) }

    func dragOut() {
        model.pressMoved(all[0], from: first, to: first)
        model.pressMoved(all[0], from: first, to: away)
        // The press ends as soon as the other drag takes over.
        model.pressEnded()
        moved?(onScreen(away))
    }
    dragOut()
    #expect(box.folder?.apps == all && model.apps == [all[1], all[2]])
    moved?(onScreen(second))
    #expect(model.apps == all && model.slot(of: all[0]) == 1)
    finished?(nil)
    #expect(model.drag?.dropped == true && model.drag?.drawnByDrag == false)
    model.finishDrop()
    #expect(box.folder?.apps == [all[1], all[0], all[2]] && model.drag == nil)

    // Dropped nowhere, it returns to its slot.
    box.folder?.apps = all
    dragOut()
    finished?(nil)
    model.finishDrop()
    #expect(box.folder?.apps == all && model.apps == all && model.drag == nil)

    // Taken by the Dock.
    dragOut()
    box.folder?.apps.removeFirst()
    finished?(nil)
    #expect(model.drag == nil && model.apps == [all[1], all[2]])
}

/// Its icon must not be picked up by a press on what is around it.
@MainActor @Test func folderIsOnlyDraggedByItsOwnIcon() throws {
    let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 400, height: 400), styleMask: [], backing: .buffered,
        defer: false)
    let view = FolderDragView(frame: CGRect(x: 100, y: 100, width: 100, height: 100))
    window.contentView?.addSubview(view)
    func press(_ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: CGPoint(x: x, y: y), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))
    }
    #expect(view.covers(try press(150, 150)))
    #expect(!view.covers(try press(150, 250)))
}

@MainActor @Test func contentsStayWhileADissolvedFolderCloses() throws {
    let box = Box(2)
    let model = PopupModel(load: { box.folder }, actions: box.actions)
    let gone = try #require(model.apps.first)
    var actions = box.actions
    actions.remove = { _ in box.folder = nil }
    let closing = PopupModel(load: { box.folder }, actions: actions)
    let kept = try #require(model.apps.last)
    closing.remove(gone)
    #expect(closing.name == "Work" && closing.apps == [kept])
}
