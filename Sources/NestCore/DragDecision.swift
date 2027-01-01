import Foundation

/// Tells "drop this app on that one" apart from an ordinary Dock reorder.
///
/// The Dock slides an icon aside as soon as the pointer is over it, and magnification moves the
/// rest, so where an icon was at the start of the drag says little. This remembers each icon's
/// frame from the moment the pointer enters it, and measures how long the pointer rests there.
public struct DragTracker {
    /// Resting this close to an icon's middle means "on it"; nearer its edge means "beside it".
    public static let centralFraction = 0.6
    public static let minimumDwell: TimeInterval = 0.5

    private static let finderPath = "/System/Library/CoreServices/Finder.app"

    private let dragged: URL
    /// The icon last entered, where it was then, and since when the pointer rests on its middle.
    private var hover: (item: DockItem, since: TimeInterval?)?

    public init(dragged: URL) { self.dragged = dragged }

    /// Call often during the drag, also while the pointer is still. `items` are live.
    public mutating func update(point: CGPoint, time: TimeInterval, items: [DockItem]) {
        let under = items.first { $0.frame.contains(point) }
        if let old = hover {
            let left = !old.item.frame.contains(point)
            let enteredOther = under.map { $0.url != old.item.url } ?? false
            if left || enteredOther { hover = nil }
        }
        if hover == nil, let under, Self.canMerge(under.url), canMerge(with: under.url) {
            hover = (under, nil)
        }
        guard let hover else { return }
        // The icon may have moved since; following it to where it is now counts too.
        let live = items.first { $0.url == hover.item.url } ?? hover.item
        let centered = [hover.item, live].contains { Self.center(of: $0).contains(point) }
        self.hover?.since = centered ? hover.since ?? time : nil
    }

    /// The icon under the pointer, whether or not it would merge yet.
    public var hovered: URL? { Self.canMerge(dragged) ? hover?.item.url : nil }

    /// The icon to merge with if the drag ended now, or nil for a reorder.
    public func target(at time: TimeInterval, optionHeld: Bool) -> DockItem? {
        guard Self.canMerge(dragged), let hover, let since = hover.since,
            optionHeld || time - since >= Self.minimumDwell
        else { return nil }
        return hover.item
    }

    private static func center(of item: DockItem) -> CGRect {
        let margin = (1 - centralFraction) / 2
        return item.frame.insetBy(
            dx: item.frame.width * margin, dy: item.frame.height * margin)
    }

    private static func canMerge(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension == "app" && url.standardizedFileURL.path != finderPath
            && Bundle(url: url)?.bundleIdentifier != NestPaths.bundleID
    }

    private func canMerge(with url: URL) -> Bool {
        url.resolvingSymlinksInPath().path != dragged.resolvingSymlinksInPath().path
    }
}
