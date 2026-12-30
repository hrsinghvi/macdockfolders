import AppKit
import NestCore

/// Reads Dock icon positions through Accessibility. Reads the Dock only, stores nothing.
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
            if let element, let item = DockInspector.item(element), item.url.path == app.path {
                return item.frame
            }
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
