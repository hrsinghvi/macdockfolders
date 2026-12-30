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
        }
        let area = screen.insetBy(dx: gap, dy: gap)
        origin.x = max(area.minX, min(origin.x, area.maxX - popup.width))
        origin.y = max(area.minY, min(origin.y, area.maxY - popup.height))
        return origin
    }
}
