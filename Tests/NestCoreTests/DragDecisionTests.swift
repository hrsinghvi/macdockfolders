import Foundation
import Testing

@testable import NestCore

private let mail = URL(filePath: "/Applications/Mail.app")
private let maps = URL(filePath: "/Applications/Maps.app")
private let notes = URL(filePath: "/Applications/Notes.app")
private let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")
private let trash = URL(filePath: "/Users/me/.Trash")

/// 100 pt icons side by side, so the central 60% of icon n is x n*100+20...n*100+80, y 20...80.
private let items = [mail, maps, notes, finder, trash].enumerated().map { index, url in
    DockItem(url: url, frame: CGRect(x: index * 100, y: 0, width: 100, height: 100))
}

private func at(_ x: Double, _ time: Double, y: Double = 50, option: Bool = false) -> DragSample {
    DragSample(point: CGPoint(x: x, y: y), time: time, optionHeld: option)
}

private func target(_ samples: [DragSample], dragged: URL = mail) -> URL? {
    DragDecision.mergeTarget(dragged: dragged, items: items, samples: samples)
}

@Test func dwellMerges() {
    #expect(target([at(50, 0), at(130, 1), at(150, 1.3), at(160, 1.6)]) == maps)
}

@Test func dwellWithoutMovementBeforeReleaseCounts() {
    #expect(target([at(50, 0), at(150, 1), at(150, 1.5)]) == maps)
}

@Test func quickPassDoesNotMerge() {
    #expect(target([at(50, 0), at(130, 1), at(150, 1.2)]) == nil)
}

@Test func reenteringResetsDwell() {
    #expect(target([at(150, 0), at(150, 1), at(195, 1.1), at(150, 1.2), at(150, 1.5)]) == nil)
    #expect(target([at(150, 0), at(195, 1.1), at(150, 1.2), at(150, 1.8)]) == maps)
}

@Test func dwellOnAnotherIconDoesNotCount() {
    #expect(target([at(150, 0), at(150, 1), at(250, 1.1), at(250, 1.3)]) == nil)
}

@Test func edgeReleaseIsReorder() {
    #expect(target([at(150, 0), at(195, 1)]) == nil)
    #expect(target([at(105, 0), at(105, 2)]) == nil)
    #expect(target([at(150, 0, y: 95), at(150, 2, y: 95)]) == nil)
    #expect(target([at(105, 0), at(105, 2, option: true)]) == nil)
}

@Test func optionMergesImmediately() {
    #expect(target([at(50, 0), at(150, 0.1, option: true)]) == maps)
    #expect(target([at(50, 0, option: true), at(150, 0.1)]) == nil)
}

@Test func selfFinderAndTrashIgnored() {
    #expect(target([at(50, 0), at(50, 2)]) == nil)
    #expect(target([at(350, 0), at(350, 2)]) == nil)
    #expect(target([at(450, 0), at(450, 2)]) == nil)
    for url in [finder, trash, URL(filePath: "/tmp/notes.txt")] {
        #expect(target([at(150, 0), at(150, 2)], dragged: url) == nil)
    }
}

@Test func appOutsideTheDockMergesAndEmptyInputDoesNot() {
    let other = URL(filePath: "/Applications/Other.app")
    #expect(target([at(150, 0), at(150, 1)], dragged: other) == maps)
    #expect(target([], dragged: other) == nil)
}
