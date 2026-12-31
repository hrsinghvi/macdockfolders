import AppKit
import NestCore

/// Reads Dock icon positions through Accessibility, and unpins apps through their Dock menu.
/// Touches the Dock only, stores nothing.
enum DockInspector {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static var edge: DockEdge {
        let raw = CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString)
        return (raw as? String).flatMap(DockEdge.init) ?? .bottom
    }

    static var tileSize: CGFloat {
        let raw = CFPreferencesCopyAppValue("tilesize" as CFString, "com.apple.dock" as CFString)
        return raw as? CGFloat ?? 64
    }

    /// macOS keeps renaming the switch that lets an app read the Dock.
    static var permissionName: String {
        if #available(macOS 27.3, *) { return "System & App Protection Override" }
        if #available(macOS 27, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    /// Finds one icon again and again without searching the whole Dock each time.
    final class Tracker {
        private var element: AXUIElement?
        private var lastSearch = Date.distantPast

        /// Nil without permission, or while the Dock restarts.
        func frame(of app: URL) -> CGRect? {
            if let element, let item = DockInspector.item(element) { return item.frame }
            element = nil
            guard lastSearch.timeIntervalSinceNow < -0.1 else { return nil }
            lastSearch = .now
            element = DockInspector.elements().first {
                DockInspector.item($0)?.url.path == app.path
            }
            return element.flatMap(DockInspector.item)?.frame
        }
    }

    /// Farther than the largest magnified icon, so the mouse elsewhere never makes Nest read the Dock.
    static func isNear(_ point: CGPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) })
        else { return false }
        let reach: CGFloat = 200
        return switch edge {
        case .left: point.x - screen.frame.minX < reach
        case .right: screen.frame.maxX - point.x < reach
        default: point.y - screen.frame.minY < reach
        }
    }

    /// App icons in the Dock. Empty without Accessibility permission.
    static func items() -> [DockItem] { elements().compactMap(item) }

    /// The middle of the gap the Dock opened for a dragged icon, if it is next to `point`.
    static func gap(in items: [DockItem], near point: CGPoint, edge: DockEdge) -> CGPoint? {
        let isRow = edge == .bottom || edge == .top
        let frames = items.map(\.frame).sorted { isRow ? $0.minX < $1.minX : $0.minY < $1.minY }
        let gaps = zip(frames, frames.dropFirst()).compactMap { before, after -> CGPoint? in
            let size = isRow ? before.width : before.height
            let (start, end) =
                isRow ? (before.maxX, after.minX) : (before.maxY, after.minY)
            let middle =
                isRow
                ? CGPoint(x: (start + end) / 2, y: before.midY)
                : CGPoint(x: before.midX, y: (start + end) / 2)
            let distance = isRow ? middle.x - point.x : middle.y - point.y
            return end - start > size / 2 && abs(distance) < size * 1.5 ? middle : nil
        }
        return gaps.min {
            hypot($0.x - point.x, $0.y - point.y) < hypot($1.x - point.x, $1.y - point.y)
        }
    }

    /// Has the Dock remove an icon by itself, which it does without a restart: it closes the gap
    /// smoothly. A running app would keep its icon, so it is left alone, unless it runs hidden.
    static func unpin(_ app: URL) async {
        let running = NSWorkspace.shared.runningApplications.contains {
            $0.activationPolicy == .regular && $0.bundleURL?.standardizedFileURL.path == app.path
        }
        guard !running,
            let title = Bundle(path: "/System/Library/CoreServices/Dock.app")?.localizedString(
                forKey: "REMOVE_FROM_DOCK", value: nil, table: "DockMenus",
                localizations: Locale.preferredLanguages.map(Locale.Language.init)),
            // A dragged icon takes a moment to return to its place.
            let icon = await soon({ elements().first { item($0)?.url.path == app.path } }),
            AXUIElementPerformAction(icon, kAXShowMenuAction as CFString) == .success,
            let menu = await soon({ children(icon).first })
        else { return }
        // By its exact name only: the menu can also quit apps.
        let remove = children(menu).flatMap(children).flatMap(children).first {
            attribute($0, kAXTitleAttribute) as? String == title
        }
        if let remove {
            AXUIElementPerformAction(remove, kAXPressAction as CFString)
        } else {
            AXUIElementPerformAction(menu, kAXCancelAction as CFString)
        }
    }

    private static func soon(_ find: () -> AXUIElement?) async -> AXUIElement? {
        for _ in 0..<100 {
            if let found = find() { return found }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    private static func elements() -> [AXUIElement] {
        guard isTrusted,
            let dock = NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.dock"
            ).first
        else { return [] }
        let lists = children(AXUIElementCreateApplication(dock.processIdentifier))
        return lists.flatMap(children)
    }

    private static func item(_ element: AXUIElement) -> DockItem? {
        // One question instead of three: the Dock answers between drawing its own animations.
        var answer: CFArray?
        let names = [kAXURLAttribute, kAXPositionAttribute, kAXSizeAttribute] as CFArray
        AXUIElementCopyMultipleAttributeValues(element, names, [], &answer)
        guard let values = answer as? [AnyObject], values.count == 3,
            let url = values[0] as? URL, url.pathExtension == "app"
        else { return nil }
        let (position, size) = (values[1], values[2])
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
            AXValueGetValue(size as! AXValue, .cgSize, &extent)
        else { return nil }
        // Accessibility uses a top-left origin on the primary screen; Cocoa uses bottom-left.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let frame = CGRect(
            x: origin.x, y: primaryHeight - origin.y - extent.height,
            width: extent.width, height: extent.height)
        return DockItem(url: url.standardizedFileURL, frame: frame)
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value
    }
}
