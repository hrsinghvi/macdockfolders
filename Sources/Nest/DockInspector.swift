import AppKit
import NestCore

/// Reads Dock icon positions through Accessibility. Reads the Dock only, stores nothing.
enum DockInspector {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static var edge: DockEdge {
        let raw = CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString)
        return (raw as? String).flatMap(DockEdge.init) ?? .bottom
    }

    /// App icons in the Dock. Empty without Accessibility permission.
    static func items() -> [DockItem] {
        guard isTrusted,
            let dock = NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.dock"
            ).first
        else { return [] }
        let lists = children(AXUIElementCreateApplication(dock.processIdentifier))
        return lists.flatMap(children).compactMap(item)
    }

    private static func item(_ element: AXUIElement) -> DockItem? {
        guard let url = attribute(element, kAXURLAttribute) as? URL, url.pathExtension == "app",
            let position = attribute(element, kAXPositionAttribute),
            let size = attribute(element, kAXSizeAttribute),
            CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &origin)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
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
