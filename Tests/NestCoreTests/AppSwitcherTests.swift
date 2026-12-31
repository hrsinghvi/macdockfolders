import AppKit
import Testing

@testable import Nest

/// Stand-ins: the tests only look at which one gets chosen.
@MainActor private func someApps() -> [NSRunningApplication] {
    Array(
        NSWorkspace.shared.runningApplications.filter {
            $0 != NSWorkspace.shared.frontmostApplication
        }.prefix(3))
}

@MainActor @Suite(.serialized) struct AppSwitcherTests {
    @Test func lettingGoSwitches() throws {
        let apps = someApps()
        try #require(apps.count == 3)
        var held = true
        var chosen: [NSRunningApplication] = []
        let switcher = AppSwitcher(
            list: { apps }, isHeld: { _ in held }, onSwitch: { chosen.append($0) })
        switcher.press(.next)
        let order = switcher.apps
        // None of them is in front, so the first is already a switch.
        #expect(Set(order) == Set(apps) && switcher.selection == 0)
        switcher.press(.next)
        switcher.press(.right)
        switcher.press(.next)
        #expect(switcher.selection == 0)
        switcher.press(.previous)
        switcher.check()
        #expect(switcher.selection == 2 && chosen.isEmpty)
        held = false
        switcher.check()
        #expect(chosen == [order[2]] && !switcher.isOpen)
    }

    @Test func escapeSwitchesNothing() {
        var chosen = 0
        let switcher = AppSwitcher(
            list: someApps, isHeld: { _ in false }, onSwitch: { _ in chosen += 1 })
        switcher.press(.next)
        switcher.press(.cancel)
        switcher.check()
        #expect(chosen == 0 && !switcher.isOpen)
    }

    @Test func quittingDoesNotSwitch() throws {
        let apps = someApps()
        try #require(apps.count == 3)
        var held = true
        var chosen = 0
        var quit: [NSRunningApplication] = []
        let switcher = AppSwitcher(
            list: { apps }, isHeld: { _ in held }, onSwitch: { _ in chosen += 1 },
            onQuit: { quit.append($0) })
        switcher.press(.next)
        let first = switcher.apps[0]
        switcher.press(.quit)
        #expect(quit == [first] && switcher.apps.count == 2)
        held = false
        switcher.check()
        #expect(chosen == 0 && !switcher.isOpen)

        // Choosing another app afterwards does switch.
        held = true
        switcher.press(.next)
        switcher.press(.quit)
        switcher.press(.next)
        held = false
        switcher.check()
        #expect(chosen == 1)
    }

    @Test func startsAtTheAppUsedBefore() throws {
        let front = try #require(NSWorkspace.shared.frontmostApplication)
        let switcher = AppSwitcher(
            list: { someApps() + [front] }, isHeld: { _ in true }, onSwitch: { _ in })
        switcher.press(.next)
        #expect(switcher.apps.first == front && switcher.selection == 1)
        switcher.close()
    }

    @Test func pointerChoosesTheIconUnderIt() {
        for count in [3, 40] {
            let layout = SwitcherLayout(count: count, screen: 1500)
            let frame = CGRect(origin: CGPoint(x: 100, y: 200), size: layout.size)
            #expect(frame.width <= 1500)
            let last = CGPoint(x: frame.maxX - SwitcherLayout.padding - 1, y: 250)
            #expect(layout.index(at: last, in: frame) == count - 1)
            #expect(layout.index(at: CGPoint(x: 101, y: 250), in: frame) == nil)
            #expect(layout.index(at: CGPoint(x: last.x, y: 100), in: frame) == nil)
        }
    }
}
