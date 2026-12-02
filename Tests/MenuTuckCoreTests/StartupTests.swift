import CoreGraphics
import Foundation
import Testing
@testable import MenuTuckCore

@Suite("Startup readiness")
struct StartupReadinessTests {
    private let controls = ControlItemFrames(
        toggle: CGRect(x: 900, y: 0, width: 20, height: 24),
        hiddenDivider: CGRect(x: 700, y: 0, width: 10, height: 24),
        alwaysHiddenDivider: CGRect(x: 500, y: 0, width: 10, height: 24)
    )

    private func snapshot(_ items: [(String, MenuBarSection)], controls: ControlItemFrames? = nil,
                          issues: [LayoutIssue] = []) -> StartupReadiness.Snapshot {
        StartupReadiness.Snapshot(controls: controls ?? self.controls, issues: issues, alwaysHiddenEnabled: true,
                                  items: items.map { (owner: $0.0, section: $0.1) })
    }

    @Test func firstScanNeverCollapsesAlone() {
        let first = snapshot([("a", .hidden), ("b", .visible)])
        #expect(StartupReadiness.decide(current: first, previous: nil, attempt: 1, elapsed: 0.2) == .retry(after: 0.4))
    }

    @Test func twoMatchingScansCollapse() {
        let scan = snapshot([("a", .hidden), ("b", .visible)])
        #expect(StartupReadiness.decide(current: scan, previous: scan, attempt: 2, elapsed: 0.8) == .collapse)
    }

    @Test func itemsStillArrivingKeepWaiting() {
        let early = snapshot([("b", .visible)])
        let later = snapshot([("a", .hidden), ("b", .visible)])
        #expect(StartupReadiness.decide(current: later, previous: early, attempt: 2, elapsed: 1) == .retry(after: 0.8))
    }

    @Test func labelChangesDoNotCountAsChanges() {
        // Two items of one app in one section collapse to one placement.
        let one = snapshot([("vpn", .hidden)])
        let two = snapshot([("vpn", .hidden), ("vpn", .hidden)])
        #expect(StartupReadiness.decide(current: two, previous: one, attempt: 2, elapsed: 1) == .collapse)
    }

    @Test func missingControlsNeverCollapseEvenWhenStable() {
        let noDivider = ControlItemFrames(toggle: controls.toggle)
        let scan = snapshot([("a", .visible)], controls: noDivider)
        #expect(!scan.controlsLocated)
        #expect(StartupReadiness.decide(current: scan, previous: scan, attempt: 3, elapsed: 2) == .retry(after: 1.2))
    }

    @Test func missingAlwaysHiddenDividerStillUsable() {
        let noAlways = ControlItemFrames(toggle: controls.toggle, hiddenDivider: controls.hiddenDivider)
        let off = StartupReadiness.Snapshot(controls: noAlways, issues: [], alwaysHiddenEnabled: false, items: [])
        let on = StartupReadiness.Snapshot(controls: noAlways, issues: [], alwaysHiddenEnabled: true, items: [])
        #expect(off.controlsLocated && !off.alwaysHiddenDividerMissing)
        #expect(on.controlsLocated && on.alwaysHiddenDividerMissing && on.isUsable)
    }

    @Test func missingAlwaysHiddenDividerWaitsALittleThenCollapses() {
        let noAlways = ControlItemFrames(toggle: controls.toggle, hiddenDivider: controls.hiddenDivider)
        let scan = snapshot([("a", .hidden)], controls: noAlways)
        // Stable, but it may still be arriving: keep looking for a few seconds.
        #expect(StartupReadiness.decide(current: scan, previous: scan, attempt: 2, elapsed: 1) == .retry(after: 0.8))
        // Behind a notch it never comes: collapse with what is known.
        #expect(StartupReadiness.decide(current: scan, previous: scan, attempt: 4, elapsed: 4.2) == .collapse)
    }

    @Test func blockingIssueWaits() {
        let scan = snapshot([("a", .hidden)], issues: [.hiddenDividerRightOfToggle])
        #expect(!scan.isUsable)
        #expect(StartupReadiness.decide(current: scan, previous: scan, attempt: 2, elapsed: 1) == .retry(after: 0.8))
    }

    @Test func deadlineCollapsesWhenUsableOtherwiseStaysExpanded() {
        let usable = snapshot([("a", .hidden)])
        let changed = snapshot([("a", .hidden), ("c", .hidden)])
        #expect(StartupReadiness.decide(current: changed, previous: usable, attempt: 9, elapsed: 20) == .collapseBestEffort)
        let broken = snapshot([("a", .hidden)], controls: ControlItemFrames())
        #expect(StartupReadiness.decide(current: broken, previous: broken, attempt: 9, elapsed: 21) == .stayExpanded)
    }

    @Test func delaysGrowAndStopAtTheDeadline() {
        let early = snapshot([])
        let later = snapshot([("a", .hidden)])
        #expect(StartupReadiness.decide(current: later, previous: early, attempt: 8, elapsed: 5) == .retry(after: 3))
        #expect(StartupReadiness.decide(current: later, previous: early, attempt: 8, elapsed: 19.5) == .retry(after: 0.5))
    }
}

@Suite("Section memory")
struct SectionMemoryStoreTests {
    @Test func roundTrip() {
        let store = SectionMemoryStore(store: MemoryStore())
        #expect(store.load().isEmpty)
        store.save(["com.a": .hidden, "com.b": .alwaysHidden, "com.c": .visible])
        #expect(store.load() == ["com.a": .hidden, "com.b": .alwaysHidden, "com.c": .visible])
        store.clear()
        #expect(store.load().isEmpty)
    }

    @Test func unreadableDataIsIgnored() {
        let backing = MemoryStore()
        backing.set(Data("nope".utf8), forKey: SectionMemoryStore.key)
        #expect(SectionMemoryStore(store: backing).load().isEmpty)
    }

    @Test func capacityDropsVisibleAppsFirst() {
        let store = SectionMemoryStore(store: MemoryStore())
        var sections: [String: MenuBarSection] = ["hidden.app": .hidden]
        for index in 0..<SectionMemoryStore.capacity { sections["visible.\(index)"] = .visible }
        store.save(sections)
        let loaded = store.load()
        #expect(loaded.count == SectionMemoryStore.capacity)
        #expect(loaded["hidden.app"] == .hidden)
    }
}
