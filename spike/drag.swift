// Throwaway test: can we tell "dropped on an icon" from "reordered the Dock"?
// Run: swift spike/drag.swift      Stop: Ctrl-C
// Only reads mouse events and Dock icon positions. Changes nothing, saves nothing.
import AppKit

// Same rule as Sources/NestCore/DragDecision.swift. Try other numbers here.
let centralFraction = 0.6
let minimumDwell = 0.5

typealias Icon = (url: URL, frame: CGRect)
typealias Sample = (point: CGPoint, time: TimeInterval)

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return value
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, "AXChildren") as? [AXUIElement] ?? []
}

func dockPID() -> pid_t? {
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        .first?.processIdentifier
}

func dockIcons() -> [Icon] {
    guard let pid = dockPID() else { return [] }
    let screenHeight = NSScreen.screens.first?.frame.height ?? 0
    return children(AXUIElementCreateApplication(pid)).flatMap(children).compactMap { element in
        guard let url = attribute(element, "AXURL") as? URL, url.pathExtension == "app",
            let position = attribute(element, "AXPosition"),
            let size = attribute(element, "AXSize")
        else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &origin)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
        let y = screenHeight - origin.y - extent.height
        return (url.standardizedFileURL, CGRect(origin: CGPoint(x: origin.x, y: y), size: extent))
    }
}

func dockIsVisible() -> Bool {
    let pid = dockPID()
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
    return windows.contains { $0[kCGWindowOwnerPID as String] as? pid_t == pid }
}

func allOnScreen(_ icons: [Icon]) -> Bool {
    icons.allSatisfy { icon in NSScreen.screens.contains { $0.frame.contains(icon.frame) } }
}

func center(_ frame: CGRect) -> CGRect {
    let margin = (1 - centralFraction) / 2
    return frame.insetBy(dx: frame.width * margin, dy: frame.height * margin)
}

func name(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }

guard AXIsProcessTrusted() else {
    print(
        """
        This test needs permission to see where the Dock icons are.
        1. Open System Settings > Privacy & Security > Accessibility.
        2. Turn on the terminal app you are using (Terminal, iTerm, ...).
        3. Quit and reopen that terminal app, then run: swift spike/drag.swift
        """)
    exit(1)
}

print(
    """
    Drag things as usual; each drag prints one result here. Your Dock really does
    reorder when you drag inside it, because this test only watches.

    1. Drag a Dock icon onto the middle of another one, hold about a second, let go.
       Do it 5 times. Want: MERGE
    2. Drag an app from a Finder window (Applications) onto the middle of a Dock app,
       hold about a second, let go. Do it 5 times. Want: MERGE
    3. Reorder the Dock the way you normally would, without thinking about this test.
       Do it 5 times. Want: REORDER
    4. Drag an icon onto another and let go at once while holding Option. Want: MERGE

    A drag that prints nothing was not noticed; please write that down too.
    Press Ctrl-C to finish.

    """)

let pasteboard = NSPasteboard(name: .drag)
var pasteboardCount = pasteboard.changeCount
var icons: [Icon] = []
var dragged: URL?
var fromDock = false
var moved = false
var samples: [Sample] = []
var drags = 0

func follow() {
    if dragged == nil, pasteboard.changeCount != pasteboardCount {
        guard pasteboard.types?.isEmpty == false else { return }
        pasteboardCount = pasteboard.changeCount
        let urls =
            pasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        if let urls, urls.count == 1, urls[0].pathExtension == "app" {
            dragged = urls[0].standardizedFileURL
        }
    }
    if dragged != nil, icons.isEmpty, dockIsVisible() {
        let found = dockIcons()
        if allOnScreen(found) { icons = found }
    }
}

func report(optionHeld: Bool) {
    guard let dragged, moved, let release = samples.last else { return }
    drags += 1
    print("Drag \(drags): \(name(dragged)) (from \(fromDock ? "the Dock" : "outside the Dock"))")
    guard !icons.isEmpty else {
        print("  Could not read the Dock icons (hidden Dock?)  =>  REORDER\n")
        return
    }
    guard let target = icons.first(where: { $0.frame.contains(release.point) }) else {
        print("  Let go over: no icon  =>  REORDER\n")
        return
    }
    let area = center(target.frame)
    let entered = samples.reversed().prefix { area.contains($0.point) }.last
    let dwell = entered.map { release.time - $0.time } ?? 0
    let finder = "/System/Library/CoreServices/Finder.app"
    let allowed =
        target.url.resolvingSymlinksInPath().path != dragged.resolvingSymlinksInPath().path
        && target.url.path != finder && dragged.path != finder
    let merge = allowed && entered != nil && (optionHeld || dwell >= minimumDwell)
    print("  Let go over: \(name(target.url)), \(entered == nil ? "near its edge" : "in its middle")")
    print("  Held there: \(String(format: "%.2f", dwell)) s, Option \(optionHeld ? "held" : "not held")")
    print("  =>  \(merge ? "MERGE" : "REORDER")\n")
}

func handle(_ event: NSEvent) {
    let point = event.locationInWindow
    if event.type == .leftMouseDown {
        dragged = nil
        moved = false
        samples = []
        icons = []
        pasteboardCount = pasteboard.changeCount
        // The app also skips clicks far from the Dock; this short test need not bother.
        let found = dockIcons()
        dragged = found.first { $0.frame.contains(point) }?.url
        if dragged != nil, !dockIsVisible() {
            print("Note: click where a hidden Dock icon would be; ignored.\n")
            dragged = nil
        }
        fromDock = dragged != nil
        if fromDock { icons = found }
    } else {
        if event.type == .leftMouseDragged { moved = true }
        follow()
    }
    if dragged != nil { samples.append((point, event.timestamp)) }
    if event.type == .leftMouseUp {
        report(optionHeld: event.modifierFlags.contains(.option))
        dragged = nil
    }
}

setlinebuf(stdout)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let monitor = NSEvent.addGlobalMonitorForEvents(
    matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: handle)
app.run()
