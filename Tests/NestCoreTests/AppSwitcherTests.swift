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
    @Test func lettingGoOfOptionSwitches() throws {
        let apps = someApps()
        try #require(apps.count == 3)
        var held = true
        var chosen: [NSRunningApplication] = []
        let switcher = AppSwitcher(
            list: { apps }, isHeld: { held }, onSwitch: { chosen.append($0) })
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
            list: someApps, isHeld: { false }, onSwitch: { _ in chosen += 1 })
        switcher.press(.next)
        switcher.press(.cancel)
        switcher.check()
        #expect(chosen == 0 && !switcher.isOpen)
    }

    @Test func startsAtTheAppUsedBefore() throws {
        let front = try #require(NSWorkspace.shared.frontmostApplication)
        let switcher = AppSwitcher(
            list: { someApps() + [front] }, isHeld: { true }, onSwitch: { _ in })
        switcher.press(.next)
        #expect(switcher.apps.first == front && switcher.selection == 1)
        switcher.close()
    }
}
