import AppKit
import Carbon.HIToolbox
import NestCore
import SwiftUI

/// A field that records a key combination while it is focused.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    /// Why a combination can't be used, such as another folder having it. Nil when it can.
    let conflict: (Shortcut) -> String?

    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RecorderField(shortcut: $shortcut, message: $message, conflict: conflict)
                .frame(minWidth: 140)
                .fixedSize()
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct RecorderField: NSViewRepresentable {
    @Binding var shortcut: Shortcut?
    @Binding var message: String?
    let conflict: (Shortcut) -> String?

    func makeNSView(context _: Context) -> RecorderButton { RecorderButton() }

    func updateNSView(_ button: RecorderButton, context _: Context) {
        button.shortcut = shortcut
        button.conflict = conflict
        button.onChange = { shortcut = $0 }
        button.onMessage = { message = $0 }
    }
}

/// The rounded field itself. It hears keys only while it has the keyboard focus.
final class RecorderButton: NSButton {
    var shortcut: Shortcut? { didSet { show() } }
    var conflict: (Shortcut) -> String? = { _ in nil }
    var onChange: (Shortcut?) -> Void = { _ in }
    var onMessage: (String?) -> Void = { _ in }
    private(set) var isRecording = false
    private let clearButton = NSButton()

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(start)
        clearButton.image = NSImage(
            systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear shortcut")
        clearButton.isBordered = false
        clearButton.contentTintColor = .tertiaryLabelColor
        clearButton.target = self
        clearButton.action = #selector(clear)
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(clearButton)
        NSLayoutConstraint.activate([
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])
        setAccessibilityLabel("Shortcut")
        show()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    // Without this, only Full Keyboard Access could focus it.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(super.intrinsicContentSize.width + 24, 140), height: 24)
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        // Not for the focus a window hands out by itself when it opens.
        let type = NSApp.currentEvent?.type
        if type == .keyDown || type == .leftMouseDown || type == .leftMouseUp { start() }
        return true
    }

    override func resignFirstResponder() -> Bool {
        stop()
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        stop()
        NotificationCenter.default.removeObserver(self)
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(stop), name: NSWindow.didResignKeyNotification,
                object: window)
        }
        super.viewWillMove(toWindow: window)
    }

    @objc func start() {
        window?.makeFirstResponder(self)
        guard !isRecording else { return }
        isRecording = true
        HotKeys.capture = { [weak self] in self?.take(.record($0)) }
        show()
    }

    @objc func stop() {
        guard isRecording else { return }
        isRecording = false
        HotKeys.capture = nil
        onMessage(nil)
        show()
    }

    @objc private func clear() {
        stop()
        shortcut = nil
        onChange(nil)
    }

    /// Command combinations come here first, before the menus can act on them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording else { return super.performKeyEquivalent(with: event) }
        return take(Shortcut.read(keyCode: event.keyCode, flags: event.modifierFlags))
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { return super.keyDown(with: event) }
        if !take(Shortcut.read(keyCode: event.keyCode, flags: event.modifierFlags)) {
            super.keyDown(with: event)
        }
    }

    /// False for a key that is none of the recorder's business, such as Tab.
    @discardableResult
    private func take(_ input: Shortcut.Input) -> Bool {
        switch input {
        case .pass: return false
        case .cancel: stop()
        case .clear: clear()
        case .record(let new):
            if let reason = conflict(new) {
                onMessage(reason)
                NSAccessibility.post(
                    element: self, notification: .announcementRequested,
                    userInfo: [.announcement: reason])
            } else {
                stop()
                shortcut = new
                onChange(new)
            }
        }
        return true
    }

    private func show() {
        let text = isRecording ? "Type Shortcut…" : shortcut?.display ?? "Record Shortcut"
        attributedTitle = NSAttributedString(
            string: text,
            attributes: [
                .foregroundColor: isRecording || shortcut == nil
                    ? NSColor.secondaryLabelColor : NSColor.controlTextColor,
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                .paragraphStyle: {
                    let style = NSMutableParagraphStyle()
                    style.alignment = .center
                    return style
                }(),
            ])
        clearButton.isHidden = shortcut == nil || isRecording
        setAccessibilityValue(isRecording ? "Recording" : shortcut?.spoken ?? "None")
        invalidateIntrinsicContentSize()
    }
}

extension Shortcut {
    /// What a key press means to the recorder.
    enum Input: Equatable {
        case pass, cancel, clear
        case record(Shortcut)
    }

    static func read(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Input {
        let held = flags.intersection([.control, .option, .shift, .command])
        let code = Int(keyCode)
        if held.isEmpty {
            if code == kVK_Escape { return .cancel }
            if code == kVK_Delete || code == kVK_ForwardDelete { return .clear }
        }
        // Shift alone would take a capital letter away from typing.
        guard !held.isDisjoint(with: [.control, .option, .command]) || functionKeys[code] != nil,
            let key = keyName(keyCode)
        else { return .pass }
        let modifiers = Self.modifierKeys.reduce(0) { held.contains($1.flag) ? $0 | $1.carbon : $0 }
        return .record(
            Shortcut(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers), key: key))
    }

    /// Why no folder should have it: Nest would take it away from every app.
    var takenByOthers: String? {
        let others = modifiers & ~UInt32(shiftKey)
        if keyCode == UInt32(kVK_Tab), others == UInt32(cmdKey) || others == UInt32(optionKey) {
            return "\(display) switches apps."
        }
        if others == UInt32(cmdKey), Self.functionKeys[Int(keyCode)] == nil {
            return "Apps use \(display) themselves. Add Control or Option."
        }
        return nil
    }

    /// In Apple's order.
    private static let modifierKeys:
        [(flag: NSEvent.ModifierFlags, carbon: Int, symbol: String, name: String)] = [
            (.control, controlKey, "⌃", "Control"),
            (.option, optionKey, "⌥", "Option"),
            (.shift, shiftKey, "⇧", "Shift"),
            (.command, cmdKey, "⌘", "Command"),
        ]

    private var held: [(flag: NSEvent.ModifierFlags, carbon: Int, symbol: String, name: String)] {
        Self.modifierKeys.filter { modifiers & UInt32($0.carbon) != 0 }
    }

    /// As menus write it, such as "⌥⌘K".
    var display: String { held.map(\.symbol).joined() + key }

    /// For VoiceOver, which skips or misreads the symbols.
    var spoken: String {
        let names = [
            "←": "Left Arrow", "→": "Right Arrow", "↑": "Up Arrow", "↓": "Down Arrow",
            "↩": "Return", "⇥": "Tab", "⌫": "Delete", "⌦": "Forward Delete", "⎋": "Escape",
        ]
        return (held.map(\.name) + [names[key] ?? key]).joined(separator: " ")
    }

    private static let functionKeys: [Int: String] = Dictionary(
        uniqueKeysWithValues: [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19,
            kVK_F20,
        ].enumerated().map { ($0.element, "F\($0.offset + 1)") })

    private static let namedKeys: [Int: String] = [
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Space: "Space",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_Home: "Home",
        kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
    ]

    /// The key as the current keyboard layout labels it.
    static func keyName(_ keyCode: UInt16) -> String? {
        if let name = namedKeys[Int(keyCode)] ?? functionKeys[Int(keyCode)] { return name }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, keyCode,
                UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length,
                &characters)
        }
        let name = String(decoding: characters.prefix(length), as: UTF16.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return status == noErr && !name.isEmpty ? name.uppercased() : nil
    }
}
