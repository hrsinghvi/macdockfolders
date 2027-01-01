import AppKit
import Carbon.HIToolbox
import NestCore
import Testing

@testable import Nest

private let all = UInt32(controlKey | optionKey | shiftKey | cmdKey)

/// Combinations nobody uses, so registering them for a moment disturbs nothing.
private func shortcut(_ code: Int, _ key: String) -> Shortcut {
    Shortcut(keyCode: UInt32(code), modifiers: all, key: key)
}

private func folder(_ shortcut: Shortcut?) -> Folder {
    var folder = Folder(name: "F", apps: [])
    folder.style.shortcut = shortcut
    return folder
}

@MainActor @Suite(.serialized) struct HotKeysTests {
    @Test func registersExactlyTheFoldersShortcuts() {
        let keys = HotKeys { _ in }
        var a = folder(shortcut(kVK_F19, "F19"))
        let b = folder(shortcut(kVK_F18, "F18"))
        keys.update([a, b, folder(nil)])
        #expect(Set(keys.registered.keys) == [a.id, b.id])
        let kept = keys.registered[b.id]?.ref

        a.style.shortcut = shortcut(kVK_F17, "F17")
        keys.update([a, b])
        #expect(keys.registered[a.id]?.shortcut == a.style.shortcut)
        #expect(keys.registered[b.id]?.ref == kept)

        keys.update([b])
        #expect(Set(keys.registered.keys) == [b.id])
    }

    /// Unchanged ones go first, so moving a combination between folders works in one update.
    @Test func combinationMovesBetweenFolders() {
        let keys = HotKeys { _ in }
        var a = folder(shortcut(kVK_F19, "F19"))
        var b = folder(nil)
        keys.update([b, a])
        (a.style.shortcut, b.style.shortcut) = (nil, a.style.shortcut)
        keys.update([b, a])
        #expect(Set(keys.registered.keys) == [b.id])
    }

    @Test func takenCombinationIsSkippedAndTriedAgain() {
        let first = folder(shortcut(kVK_F19, "F19"))
        let second = folder(shortcut(kVK_F19, "F19"))
        let keys = HotKeys { _ in }
        keys.update([first, second])
        #expect(Set(keys.registered.keys) == [first.id])
        keys.update([second])
        #expect(Set(keys.registered.keys) == [second.id])
    }

    @Test func goingAwayFreesTheCombinations() {
        let one = folder(shortcut(kVK_F19, "F19"))
        do {
            let keys = HotKeys { _ in }
            keys.update([one])
        }
        let keys = HotKeys { _ in }
        keys.update([one])
        #expect(Set(keys.registered.keys) == [one.id])
    }

    @Test func pressOpensTheFolderUnlessARecorderTakesIt() throws {
        var opened: [UUID] = []
        let keys = HotKeys { opened.append($0) }
        let one = folder(shortcut(kVK_F19, "F19"))
        keys.update([one])
        let id = try #require(keys.registered[one.id]?.id)

        press(id)
        #expect(opened == [one.id])

        var captured: [Shortcut] = []
        HotKeys.capture = { captured.append($0) }
        defer { HotKeys.capture = nil }
        press(id)
        #expect(opened == [one.id])
        #expect(captured == [one.style.shortcut!])
    }

    /// The event macOS would send, delivered to this process only.
    private func press(_ id: UInt32) {
        var event: EventRef?
        CreateEvent(
            nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        var hotKey = EventHotKeyID(signature: HotKeys.signature, id: id)
        SetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            MemoryLayout<EventHotKeyID>.size, &hotKey)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
    }
}

@MainActor @Test func shortcutsReadTheWayMenusWriteThem() {
    #expect(Shortcut(keyCode: 40, modifiers: all, key: "K").display == "⌃⌥⇧⌘K")
    #expect(Shortcut(keyCode: 40, modifiers: UInt32(cmdKey | optionKey), key: "K").display == "⌥⌘K")
    #expect(Shortcut(keyCode: 96, modifiers: 0, key: "F5").display == "F5")
    #expect(
        Shortcut(keyCode: 40, modifiers: all, key: "K").spoken == "Control Option Shift Command K")
    #expect(Shortcut(keyCode: 123, modifiers: 0, key: "←").spoken == "Left Arrow")
}

@MainActor @Test func keysHaveNames() {
    #expect(Shortcut.keyName(UInt16(kVK_LeftArrow)) == "←")
    #expect(Shortcut.keyName(UInt16(kVK_Return)) == "↩")
    #expect(Shortcut.keyName(UInt16(kVK_Tab)) == "⇥")
    #expect(Shortcut.keyName(UInt16(kVK_Space)) == "Space")
    #expect(Shortcut.keyName(UInt16(kVK_F12)) == "F12")
    // Depends on the keyboard layout: one uppercase character.
    let letter = Shortcut.keyName(UInt16(kVK_ANSI_K))
    #expect(letter?.count == 1 && letter == letter?.uppercased())
}

@MainActor @Test func recorderAcceptsOnlyUsableCombinations() {
    func read(_ code: Int, _ flags: NSEvent.ModifierFlags) -> Shortcut.Input {
        Shortcut.read(keyCode: UInt16(code), flags: flags)
    }
    #expect(read(kVK_Escape, []) == .cancel)
    #expect(read(kVK_Delete, []) == .clear)
    #expect(read(kVK_ForwardDelete, [.function]) == .clear)
    #expect(read(kVK_Tab, []) == .pass)
    #expect(read(kVK_Tab, .shift) == .pass)
    #expect(read(kVK_ANSI_K, []) == .pass)
    #expect(read(kVK_ANSI_K, .shift) == .pass)
    #expect(
        read(kVK_F5, .function)
            == .record(Shortcut(keyCode: UInt32(kVK_F5), modifiers: 0, key: "F5")))
    let space = Shortcut(
        keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | shiftKey), key: "Space")
    #expect(read(kVK_Space, [.option, .shift, .capsLock]) == .record(space))
    // With a modifier, Esc and Delete are ordinary keys.
    let delete = Shortcut(keyCode: UInt32(kVK_Delete), modifiers: UInt32(cmdKey), key: "⌫")
    #expect(read(kVK_Delete, .command) == .record(delete))
}

@MainActor @Test func shortcutsEveryAppNeedsAreRefused() {
    func shortcut(_ code: Int, _ modifiers: Int) -> Shortcut {
        Shortcut(keyCode: UInt32(code), modifiers: UInt32(modifiers), key: "X")
    }
    #expect(shortcut(kVK_ANSI_C, cmdKey).takenByOthers != nil)
    #expect(shortcut(kVK_ANSI_C, cmdKey | shiftKey).takenByOthers != nil)
    #expect(shortcut(kVK_Tab, optionKey).takenByOthers != nil)
    #expect(shortcut(kVK_ANSI_C, cmdKey | optionKey).takenByOthers == nil)
    #expect(shortcut(kVK_ANSI_C, optionKey).takenByOthers == nil)
    #expect(shortcut(kVK_F5, cmdKey).takenByOthers == nil)
}
