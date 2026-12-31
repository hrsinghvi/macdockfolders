import Carbon.HIToolbox
import NestCore

/// Folder shortcuts, registered with macOS. Nest only hears of these combinations, never of typing.
final class HotKeys {
    struct Registration {
        let shortcut: Shortcut
        let id: UInt32
        let ref: EventHotKeyRef
    }

    static let signature: OSType = 0x4E65_7374  // "Nest"
    /// While a shortcut is being recorded, presses of registered ones go here: macOS would
    /// otherwise never let the recorder see them.
    static var capture: ((Shortcut) -> Void)?
    private static var lastID: UInt32 = 0

    private(set) var registered: [UUID: Registration] = [:]
    private let onPress: (UUID) -> Void
    private var handler: EventHandlerRef?

    init(onPress: @escaping (UUID) -> Void) {
        self.onPress = onPress
        var pressed = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                var id = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil,
                    &id)
                guard let context, id.signature == HotKeys.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                return MainActor.assumeIsolated {
                    Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue().pressed(id.id)
                }
            }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    isolated deinit {
        for key in registered.values { UnregisterEventHotKey(key.ref) }
        if let handler { RemoveEventHandler(handler) }
    }

    /// Makes exactly these folders' shortcuts work. One that macOS refuses, because it is taken,
    /// is left out and tried again next time.
    func update(_ folders: [Folder]) {
        var wanted: [UUID: Shortcut] = [:]
        for folder in folders { wanted[folder.id] = folder.style.shortcut }
        for (folder, key) in registered
        where wanted[folder]?.keyCode != key.shortcut.keyCode
            || wanted[folder]?.modifiers != key.shortcut.modifiers
        {
            UnregisterEventHotKey(key.ref)
            registered[folder] = nil
        }
        for folder in folders where registered[folder.id] == nil {
            guard let shortcut = folder.style.shortcut else { continue }
            Self.lastID += 1
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                shortcut.keyCode, shortcut.modifiers,
                EventHotKeyID(signature: Self.signature, id: Self.lastID),
                GetApplicationEventTarget(), 0, &ref)
            guard status == noErr, let ref else { continue }
            registered[folder.id] = Registration(shortcut: shortcut, id: Self.lastID, ref: ref)
        }
    }

    private func pressed(_ id: UInt32) -> OSStatus {
        guard let (folder, key) = registered.first(where: { $0.value.id == id }) else {
            return OSStatus(eventNotHandledErr)
        }
        if let capture = Self.capture { capture(key.shortcut) } else { onPress(folder) }
        return noErr
    }
}
