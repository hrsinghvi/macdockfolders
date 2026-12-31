import AppKit

/// Takes left clicks meant for covered Dock icons away from the Dock, or the release at the end of
/// a drag. Mouse only, and exists only while an icon is covered or dragged.
final class ClickTap {
    private let releases: Bool
    /// Returns what a click at this point does, or nil to leave it alone.
    private let action: (CGPoint) -> (() -> Void)?
    private var pending: (() -> Void)?
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    /// `releases`: asks for every release, not only after taking the press.
    init?(releases: Bool = false, action: @escaping (CGPoint) -> (() -> Void)?) {
        self.action = action
        self.releases = releases
        let events: CGEventMask =
            1 << CGEventType.leftMouseDown.rawValue | 1 << CGEventType.leftMouseUp.rawValue
        let callback: CGEventTapCallBack = { _, type, event, context in
            let tap = Unmanaged<ClickTap>.fromOpaque(context!).takeUnretainedValue()
            // The tap runs on the main run loop.
            let taken = MainActor.assumeIsolated { tap.takes(type) }
            return taken ? nil : Unmanaged.passUnretained(event)
        }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: events, callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return nil }
        self.port = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    isolated deinit {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    private func takes(_ type: CGEventType) -> Bool {
        switch type {
        case .leftMouseDown where !releases:
            pending = action(NSEvent.mouseLocation)
            return pending != nil
        case .leftMouseDown: return false
        case .leftMouseUp:
            if releases { pending = action(NSEvent.mouseLocation) }
            guard let click = pending else { return false }
            pending = nil
            // Not from inside the callback: opening a popup would hold up the mouse.
            DispatchQueue.main.async(execute: click)
            return true
        default:
            // macOS switches a slow tap off.
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
    }
}
