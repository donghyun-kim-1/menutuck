import Testing
@testable import MenuTuckCore

@Suite("Move checks")
struct MoveCheckTests {
    private func refusal(_ current: MenuBarSection, _ target: MenuBarSection, alwaysHidden: Bool = true,
                         accessibility: Bool = true, moving: Bool = false) -> MoveCheck.Refusal? {
        MoveCheck.refusal(current: current, target: target, alwaysHiddenEnabled: alwaysHidden,
                          hasAccessibility: accessibility, alreadyMoving: moving)
    }

    @Test func allowedMoves() {
        #expect(refusal(.visible, .hidden) == nil)
        #expect(refusal(.hidden, .alwaysHidden) == nil)
        #expect(refusal(.alwaysHidden, .visible, alwaysHidden: false) == nil)  // out of a disabled one is fine
    }

    @Test func sameSection() {
        #expect(refusal(.hidden, .hidden) == .sameSection(.hidden))
    }

    @Test func disabledSection() {
        #expect(refusal(.hidden, .alwaysHidden, alwaysHidden: false) == .sectionDisabled(.alwaysHidden))
    }

    @Test func permissionAndQueueComeFirst() {
        #expect(refusal(.hidden, .hidden, accessibility: false) == .noAccessibility)
        #expect(refusal(.visible, .hidden, moving: true) == .alreadyMoving)
    }
}

@Suite("Move outcome")
struct MoveOutcomeTests {
    @Test func landedWhereAsked() {
        let outcome = MoveOutcome.after(name: "UpNote", target: .hidden, landed: .hidden)
        #expect(outcome.kind == .success)
        #expect(outcome.message.contains("숨김 영역으로 옮겼습니다"))
    }

    @Test func landedElsewhereReportsTheActualSection() {
        let outcome = MoveOutcome.after(name: "UpNote", target: .hidden, landed: .visible)
        #expect(outcome.kind == .failure)
        #expect(outcome.message.contains("지금은 표시 영역에 있습니다"))
    }

    @Test func vanished() {
        #expect(MoveOutcome.after(name: "UpNote", target: .hidden, landed: nil).kind == .failure)
    }

    @Test func splitAppNamed() {
        let outcome = MoveOutcome.after(name: "CPU", target: .hidden, landed: .hidden, splitApp: "iStat Menus")
        #expect(outcome.kind == .success)
        #expect(outcome.message.contains("iStat Menus"))
    }
}

@Suite("Split apps")
struct SplitAppsTests {
    private func item(_ bundle: String?, _ section: MenuBarSection, id: String? = nil, name: String = "App") -> SplitApps.Item {
        SplitApps.Item(ownerBundleID: bundle, identifier: id, appName: name, section: section)
    }

    @Test func oneSectionPerAppIsNotSplit() {
        #expect(SplitApps.find([item("a", .hidden), item("a", .hidden), item("b", .visible)]).isEmpty)
    }

    @Test func shownAndHiddenIsSplitAndShown() {
        let splits = SplitApps.find([item("istat", .visible, name: "iStat Menus"), item("istat", .hidden, name: "iStat Menus")])
        #expect(splits.count == 1)
        #expect(splits[0].appName == "iStat Menus")
        #expect(splits[0].alwaysShown)
        #expect(splits[0].message.contains("iStat Menus"))
    }

    @Test func hiddenAndAlwaysHiddenIsSplitButNotAlwaysShown() {
        let splits = SplitApps.find([item("a", .hidden), item("a", .alwaysHidden)])
        #expect(splits.count == 1)
        #expect(!splits[0].alwaysShown)
    }

    @Test func appleExtrasAndOwnerlessItemsAreHiddenOneByOne() {
        let items = [
            item("com.apple.controlcenter", .visible, id: "com.apple.menuextra.wifi"),
            item("com.apple.controlcenter", .hidden, id: "com.apple.menuextra.bluetooth"),
            item(nil, .visible), item(nil, .hidden),
            item(SystemMenuExtra.agentBundleID, .visible), item(SystemMenuExtra.agentBundleID, .hidden),
        ]
        #expect(SplitApps.find(items).isEmpty)
    }
}

@Suite("Move queue")
struct MoveQueueTests {
    @Test func oneAtATimeInOrder() {
        var queue = MoveQueue<String>()
        let addedA = queue.enqueue("a", to: .hidden)
        let addedB = queue.enqueue("b", to: .visible)
        #expect(addedA && addedB)
        let first = queue.next()
        #expect(first?.item == "a")
        let whileRunning = queue.next()
        #expect(whileRunning == nil)  // "a" still running
        queue.finish()
        let second = queue.next()
        #expect(second?.item == "b" && second?.target == .visible)
        queue.finish()
        let none = queue.next()
        #expect(none == nil)
    }

    @Test func sameItemOnlyOnce() {
        var queue = MoveQueue<String>()
        let first = queue.enqueue("a", to: .hidden)
        let duplicate = queue.enqueue("a", to: .visible)
        #expect(first && !duplicate)
        _ = queue.next()
        let whileRunning = queue.enqueue("a", to: .visible)
        #expect(!whileRunning)
        queue.finish()
        let afterwards = queue.enqueue("a", to: .visible)
        #expect(afterwards)
    }
}
