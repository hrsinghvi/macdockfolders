import AppKit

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
