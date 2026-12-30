import Foundation

public enum PopupPlacement {
    /// Space kept between the popup and the icon, and between the popup and the screen edge.
    static let gap: CGFloat = 6

    /// Bottom-left corner of the popup in Cocoa coordinates: centered on the icon, on the side
    /// facing away from the Dock, pushed back inside `screen` where needed.
    public static func origin(
        anchor: CGRect, popup: CGSize, screen: CGRect, edge: DockEdge
    ) -> CGPoint {
        var origin = CGPoint(
            x: anchor.midX - popup.width / 2, y: anchor.midY - popup.height / 2)
        switch edge {
        case .bottom: origin.y = anchor.maxY + gap
        case .left: origin.x = anchor.maxX + gap
        case .right: origin.x = anchor.minX - gap - popup.width
        case .top: origin.y = anchor.minY - gap - popup.height
        }
        let area = screen.insetBy(dx: gap, dy: gap)
        origin.x = max(area.minX, min(origin.x, area.maxX - popup.width))
        origin.y = max(area.minY, min(origin.y, area.maxY - popup.height))
        return origin
    }

    /// The next anchor for an open popup, given where the icon is now. Follows the icon's middle
    /// along the Dock. Across it, only ever moves away, so magnification and auto-hide do not make
    /// the popup bob up and down or cover the icon.
    public static func follow(
        _ old: CGRect?, icon: CGRect, screen: CGRect, edge: DockEdge
    ) -> CGRect {
        // A hidden Dock's icons are off screen; this is about where they are when it shows.
        let margin: CGFloat = 8
        var anchor = icon
        // The Dock reports more room beyond an icon than it draws; without this its name label
        // shows between the icon and the popup.
        let blank = (edge == .left || edge == .right ? icon.width : icon.height) * 0.2
        switch edge {
        case .bottom, .top:
            let top = max(
                old?.maxY ?? -.infinity, icon.maxY - blank,
                screen.minY + icon.height + margin - blank)
            anchor.size.height = top - icon.minY
        case .left:
            let right = max(
                old?.maxX ?? -.infinity, icon.maxX - blank,
                screen.minX + icon.width + margin - blank)
            anchor.size.width = right - icon.minX
        case .right:
            let left = min(
                old?.minX ?? .infinity, icon.minX + blank,
                screen.maxX - icon.width - margin + blank)
            anchor.origin.x = left
            anchor.size.width = icon.maxX - left
        }
        return anchor
    }

    /// Stands in for the icon when it can't be looked up: a point moved onto the Dock's edge.
    public static func guess(
        at point: CGPoint, tile: CGFloat, screen: CGRect, edge: DockEdge
    ) -> CGRect {
        let size = CGSize(width: tile, height: tile)
        var origin = CGPoint(x: point.x - tile / 2, y: point.y - tile / 2)
        switch edge {
        case .bottom: origin.y = screen.minY
        case .left: origin.x = screen.minX
        case .right: origin.x = screen.maxX - tile
        case .top: origin.y = screen.maxY - tile
        }
        return CGRect(origin: origin, size: size)
    }
}
