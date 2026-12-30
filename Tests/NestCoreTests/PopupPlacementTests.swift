import Foundation
import Testing

@testable import NestCore

private let popup = CGSize(width: 250, height: 300)
private let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
private let second = CGRect(x: -1920, y: -300, width: 1920, height: 1080)

/// An icon on the given edge, `along` from 0 (left or bottom end) to 1.
private func icon(_ edge: DockEdge, along: CGFloat, on screen: CGRect) -> CGRect {
    let size = CGSize(width: 64, height: 64)
    let x = screen.minX + along * (screen.width - size.width)
    let y = screen.minY + along * (screen.height - size.height)
    switch edge {
    case .bottom: return CGRect(origin: CGPoint(x: x, y: screen.minY), size: size)
    case .left: return CGRect(origin: CGPoint(x: screen.minX, y: y), size: size)
    case .right: return CGRect(origin: CGPoint(x: screen.maxX - size.width, y: y), size: size)
    }
}

@Test(arguments: [DockEdge.bottom, .left, .right], [main, second])
func popupStaysOnScreenBesideTheIcon(edge: DockEdge, screen: CGRect) {
    for along in [0, 0.5, 1] as [CGFloat] {
        let anchor = icon(edge, along: along, on: screen)
        let origin = PopupPlacement.origin(
            anchor: anchor, popup: popup, screen: screen, edge: edge)
        let frame = CGRect(origin: origin, size: popup)
        #expect(screen.contains(frame), "\(edge) at \(along)")
        #expect(!frame.intersects(anchor), "\(edge) at \(along)")
    }
}

@Test(arguments: [main, second])
func popupCentersOnTheIcon(screen: CGRect) {
    let below = icon(.bottom, along: 0.5, on: screen)
    let above = PopupPlacement.origin(
        anchor: below, popup: popup, screen: screen, edge: .bottom)
    #expect(above.x + popup.width / 2 == below.midX)
    #expect(above.y > below.maxY)

    let side = icon(.right, along: 0.5, on: screen)
    let beside = PopupPlacement.origin(
        anchor: side, popup: popup, screen: screen, edge: .right)
    #expect(beside.y + popup.height / 2 == side.midY)
    #expect(beside.x + popup.width < side.minX)
}

/// An auto-hidden Dock reports icons beyond the screen edge.
@Test func hiddenDockStillGetsAnOnScreenPopup() {
    let anchor = CGRect(x: 700, y: -80, width: 64, height: 64)
    let origin = PopupPlacement.origin(anchor: anchor, popup: popup, screen: main, edge: .bottom)
    #expect(main.contains(CGRect(origin: origin, size: popup)))
}
