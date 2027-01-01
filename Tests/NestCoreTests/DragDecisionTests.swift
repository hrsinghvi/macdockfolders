import Foundation
import Testing

@testable import Nest
@testable import NestCore

private func app(_ name: String) -> URL { URL(filePath: "/Applications/\(name).app") }
private func item(_ name: String, at x: CGFloat) -> DockItem {
    DockItem(url: app(name), frame: CGRect(x: x, y: 0, width: 100, height: 100))
}
private let middle = CGPoint(x: 150, y: 50)

/// Moves through `points` 0.1 s apart, with the same icons throughout.
private func target(
    _ points: [CGPoint], items: [DockItem], dragged: URL = app("Dragged"), option: Bool = false
) -> String? {
    var tracker = DragTracker(dragged: dragged)
    for (i, point) in points.enumerated() {
        tracker.update(point: point, time: Double(i) / 10, items: items)
    }
    return tracker.target(at: Double(points.count - 1) / 10, optionHeld: option)?
        .url.deletingPathExtension().lastPathComponent
}

@Test func restingOnAnIconMerges() {
    #expect(target(Array(repeating: middle, count: 7), items: [item("A", at: 100)]) == "A")
}

@Test func quickPassDoesNotMerge() {
    #expect(target(Array(repeating: middle, count: 3), items: [item("A", at: 100)]) == nil)
}

@Test func restingBesideAnIconIsAReorder() {
    let edge = CGPoint(x: 108, y: 50)
    #expect(target(Array(repeating: edge, count: 9), items: [item("A", at: 100)]) == nil)
}

@Test func optionMergesImmediately() {
    #expect(target([middle], items: [item("A", at: 100)], option: true) == "A")
}

@Test func leavingResetsTheWait() {
    let away = CGPoint(x: 150, y: 400)
    let points = Array(repeating: middle, count: 5) + [away] + Array(repeating: middle, count: 4)
    #expect(target(points, items: [item("A", at: 100)]) == nil)
}

@Test func selfFinderAndNonAppsAreIgnored() {
    let rest = Array(repeating: middle, count: 9)
    #expect(target(rest, items: [item("A", at: 100)], dragged: app("A")) == nil)
    let frame = CGRect(x: 100, y: 0, width: 100, height: 100)
    let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")
    for url in [finder, URL(filePath: "/Users/me/Downloads")] {
        #expect(target(rest, items: [DockItem(url: url, frame: frame)]) == nil)
    }
}

/// Recorded on a real magnified Dock: Spotify dragged from the left onto Calendar, which slides
/// away to the left before the pointer reaches its middle.
@Test func mergesThoughTheDockSlidesTheIconAside() {
    var tracker = DragTracker(dragged: app("Spotify"))
    let recorded: [(time: Double, pointer: CGFloat, calendar: CGFloat, outlook: CGFloat)] = [
        (0.00, 531, 629, 745), (0.32, 577, 625, 735), (0.39, 590, 622, 733),
        (0.46, 601, 618, 729), (0.52, 612, 598, 727), (0.59, 620, 564, 725),
        (0.65, 626, 517, 723), (0.71, 629, 487, 722), (0.80, 629, 478, 721),
        (1.20, 629, 478, 721), (1.70, 629, 478, 721),
    ]
    func at(_ name: String, _ center: CGFloat) -> DockItem {
        DockItem(url: app(name), frame: CGRect(x: center - 60, y: 8, width: 120, height: 137))
    }
    for r in recorded {
        tracker.update(
            point: CGPoint(x: r.pointer, y: 74), time: r.time,
            items: [at("Calendar", r.calendar), at("Outlook", r.outlook)])
        if r.time < 0.9 { #expect(tracker.target(at: r.time, optionHeld: false) == nil) }
    }
    #expect(tracker.target(at: 1.7, optionHeld: false)?.url == app("Calendar"))
}

/// Seen on a left Dock: the icon moves under the pointer after the pointer came in at its edge.
@Test func restingOnTheMovedIconMerges() {
    var tracker = DragTracker(dragged: app("Dragged"))
    let point = CGPoint(x: 105, y: 50)
    tracker.update(point: point, time: 0, items: [item("A", at: 100)])
    for time in [0.1, 0.4, 0.7] {
        tracker.update(point: point, time: time, items: [item("A", at: 55)])
    }
    #expect(tracker.target(at: 0.7, optionHeld: false)?.url == app("A"))
}

@MainActor @Test func gapBesideAnIconIsFound() {
    let row = [0, 100, 300, 400].map {
        DockItem(
            url: URL(filePath: "/\($0).app"), frame: CGRect(x: $0, y: 0, width: 100, height: 110))
    }
    let gap = DockInspector.gap(in: row, near: CGPoint(x: 180, y: 50), edge: .bottom)
    #expect(gap == CGPoint(x: 250, y: 55))
    #expect(DockInspector.gap(in: row, near: CGPoint(x: 20, y: 50), edge: .bottom) == nil)
    #expect(
        DockInspector.gap(in: Array(row.prefix(2)), near: CGPoint(x: 90, y: 50), edge: .bottom)
            == nil)
}

@Test func nestItselfIsNoTarget() throws {
    let nest = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)/Nest.app")
    let contents = nest.appending(path: "Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: nest.deletingLastPathComponent()) }
    try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": NestPaths.bundleID], format: .xml, options: 0
    ).write(to: contents.appending(path: "Info.plist"))
    let item = DockItem(url: nest, frame: CGRect(x: 100, y: 0, width: 100, height: 100))
    var tracker = DragTracker(dragged: app("A"))
    tracker.update(point: middle, time: 0, items: [item])
    #expect(tracker.target(at: 9, optionHeld: false) == nil)
    #expect(DragTracker(dragged: nest).hovered == nil)
}
