import AppKit
import CoreAudio
import Synchronization

/// The Command-Tab of macOS. There is no public way to turn it off, and it stays off after the app
/// that did so is gone, so it is turned on again however Nest ends, short of a force quit.
enum SystemSwitcher {
    private typealias Set = @convention(c) (Int32, Bool) -> Int32
    /// Looked up ahead, as a crash handler can't.
    private nonisolated static let set: Set? = dlsym(
        UnsafeMutableRawPointer(bitPattern: -2), "CGSSetSymbolicHotKeyEnabled"
    ).map { unsafeBitCast($0, to: Set.self) }
    private static var isOn = true

    static func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        for end in [SIGTERM, SIGINT, SIGHUP, SIGTRAP, SIGABRT, SIGILL, SIGSEGV, SIGBUS] {
            signal(end, on ? SIG_DFL : turnOnAndEnd)
        }
        apply(on)
    }

    private nonisolated static let turnOnAndEnd: @convention(c) (Int32) -> Void = { end in
        apply(true)
        signal(end, SIG_DFL)
        raise(end)
    }

    private nonisolated static func apply(_ on: Bool) {
        // Command-Tab and Command-Shift-Tab.
        _ = set?(1, on)
        _ = set?(2, on)
    }
}

/// A window of another app, through Accessibility.
nonisolated struct AppWindow: @unchecked Sendable {
    let title: String
    let isMinimized: Bool
    fileprivate let element: AXUIElement?

    init(title: String, isMinimized: Bool = false) {
        self.init(title: title, isMinimized: isMinimized, element: nil)
    }

    private init(title: String, isMinimized: Bool, element: AXUIElement?) {
        (self.title, self.isMinimized, self.element) = (title, isMinimized, element)
    }

    func raise() {
        guard let element else { return }
        if isMinimized {
            AXUIElementSetAttributeValue(
                element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    /// Asks all apps at once, so that a slow one doesn't hold up the rest.
    static func all(of apps: [pid_t]) -> [[AppWindow]] {
        // An app asking itself would wait for its own main thread.
        let own = getpid()
        let found = Mutex([[AppWindow]](repeating: [], count: apps.count))
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            guard apps[index] != own else { return }
            let windows = windows(of: apps[index])
            found.withLock { $0[index] = windows }
        }
        return found.withLock { $0 }
    }

    private static func windows(of app: pid_t) -> [AppWindow] {
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.1)
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
        return (value as? [AXUIElement] ?? []).compactMap { window in
            AXUIElementSetMessagingTimeout(window, 0.1)
            var answer: CFArray?
            let names =
                [kAXSubroleAttribute, kAXTitleAttribute, kAXMinimizedAttribute] as CFArray
            AXUIElementCopyMultipleAttributeValues(window, names, [], &answer)
            guard let values = answer as? [Any], values.count == 3,
                values[0] as? String == kAXStandardWindowSubrole
            else { return nil }
            return AppWindow(
                title: values[1] as? String ?? "", isMinimized: values[2] as? Bool ?? false,
                element: window)
        }
    }
}

enum AudioOutput {
    /// Bundle ids of the processes playing sound. Only says that they do; needs no permission.
    static func apps() -> [String] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0
        else { return [] }
        var processes = [AudioObjectID](
            repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &processes) == noErr
        else { return [] }
        return processes.compactMap { process in
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            var output = address(kAudioProcessPropertyIsRunningOutput)
            guard AudioObjectGetPropertyData(process, &output, 0, nil, &size, &running) == noErr,
                running != 0
            else { return nil }
            var id: Unmanaged<CFString>?
            size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var bundle = address(kAudioProcessPropertyBundleID)
            guard AudioObjectGetPropertyData(process, &bundle, 0, nil, &size, &id) == noErr
            else { return nil }
            return id?.takeRetainedValue() as String?
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector)
        -> AudioObjectPropertyAddress
    {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }
}
