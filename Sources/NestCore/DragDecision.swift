import Foundation

/// One pointer position during a drag. `point` is in Cocoa global coordinates.
public struct DragSample: Sendable {
    public let point: CGPoint
    public let time: TimeInterval
    public let optionHeld: Bool

    public init(point: CGPoint, time: TimeInterval, optionHeld: Bool) {
        self.point = point
        self.time = time
        self.optionHeld = optionHeld
    }
}

/// Tells "drop this app on that one" apart from an ordinary Dock reorder.
public enum DragDecision {
    /// Tuning knobs: change these if the hands-on test shows false or missed merges.
    public static let centralFraction = 0.6
    public static let minimumDwell: TimeInterval = 0.5

    private static let finderPath = "/System/Library/CoreServices/Finder.app"

    /// The app `dragged` was dropped on, or nil for a reorder.
    /// `items` are the frames from before the Dock slid icons aside; the last sample is the release.
    public static func mergeTarget(
        dragged: URL, items: [DockItem], samples: [DragSample]
    ) -> URL? {
        guard let release = samples.last, canMerge(dragged),
            let target = items.first(where: { center(of: $0).contains(release.point) }),
            canMerge(target.url), !isSame(target.url, dragged)
        else { return nil }
        if release.optionHeld { return target.url }
        // Holding still sends no events, so dwell runs from entering the target to the release.
        let area = center(of: target)
        let entered = samples.reversed().prefix { area.contains($0.point) }.last ?? release
        return release.time - entered.time >= minimumDwell ? target.url : nil
    }

    private static func center(of item: DockItem) -> CGRect {
        let margin = (1 - centralFraction) / 2
        return item.frame.insetBy(
            dx: item.frame.width * margin, dy: item.frame.height * margin)
    }

    private static func canMerge(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension == "app" && url.standardizedFileURL.path != finderPath
    }

    private static func isSame(_ a: URL, _ b: URL) -> Bool {
        a.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path
    }
}
