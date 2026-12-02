import Testing
@testable import MenuTuckCore

@Suite("Visibility plan (macOS 27 assessment mode)")
struct VisibilityPlanTests {
    typealias Entry = VisibilityPlan.Entry
    let running: Set<String> = ["com.a", "com.b", "com.c", "com.untracked", "dev.menutuck.MenuTuck"]
    let me: Set<String> = ["dev.menutuck.MenuTuck"]

    func entry(_ bundle: String?, _ section: MenuBarSection, id: String? = nil) -> Entry {
        Entry(ownerBundleID: bundle, identifier: id, section: section)
    }

    @Test func collapsedHidesConcealedAppsOnly() {
        let plan = VisibilityPlan.make(
            entries: [entry("com.a", .visible), entry("com.b", .hidden), entry("com.c", .alwaysHidden)],
            revealed: BarState.collapsed.revealedSections, runningBundleIDs: running, alwaysAllowed: me
        )
        #expect(plan.concealedBundleIDs == ["com.b", "com.c"])
        #expect(plan.allowedBundleIDs == ["com.a", "com.untracked", "dev.menutuck.MenuTuck"])
        #expect(plan.allowedSystemItems == SystemMenuExtra.allRawValues)
        #expect(!plan.concealsNothing)
    }

    @Test func expandedStillHidesAlwaysHidden() {
        let plan = VisibilityPlan.make(
            entries: [entry("com.a", .visible), entry("com.b", .hidden), entry("com.c", .alwaysHidden)],
            revealed: BarState.expanded.revealedSections, runningBundleIDs: running, alwaysAllowed: me
        )
        #expect(plan.concealedBundleIDs == ["com.c"])
        #expect(plan.allowedBundleIDs.contains("com.b"))
    }

    @Test func expandedAllConcealsNothing() {
        let plan = VisibilityPlan.make(
            entries: [entry("com.b", .hidden), entry(SystemMenuExtra.agentBundleID, .hidden, id: "com.apple.menuextra.wifi")],
            revealed: BarState.expandedAll.revealedSections, runningBundleIDs: running, alwaysAllowed: me
        )
        #expect(plan.concealsNothing)
    }

    @Test func splitAppsStayVisible() {
        let plan = VisibilityPlan.make(
            entries: [entry("com.a", .visible), entry("com.a", .hidden)],
            revealed: BarState.collapsed.revealedSections, runningBundleIDs: running, alwaysAllowed: me
        )
        #expect(plan.splitBundleIDs == ["com.a"])
        #expect(plan.concealedBundleIDs.isEmpty)
        #expect(plan.allowedBundleIDs.contains("com.a"))
    }

    @Test func menuTuckIsNeverHidden() {
        let plan = VisibilityPlan.make(
            entries: [entry("dev.menutuck.MenuTuck", .hidden)],
            revealed: BarState.collapsed.revealedSections, runningBundleIDs: running, alwaysAllowed: me
        )
        #expect(plan.allowedBundleIDs.contains("dev.menutuck.MenuTuck"))
        #expect(plan.concealedBundleIDs.isEmpty)
    }

    @Test func systemExtrasUseEnumValues() {
        let plan = VisibilityPlan.make(
            entries: [
                entry(SystemMenuExtra.agentBundleID, .hidden, id: "com.apple.menuextra.wifi"),
                entry(SystemMenuExtra.agentBundleID, .visible, id: "com.apple.menuextra.clock"),
                entry(SystemMenuExtra.agentBundleID, .hidden, id: "com.apple.menuextra.focusmodes"),
            ],
            revealed: BarState.collapsed.revealedSections, runningBundleIDs: running, alwaysAllowed: me
        )
        #expect(!plan.allowedSystemItems.contains(6))  // wifi hidden
        #expect(plan.allowedSystemItems.contains(2))   // clock shown
        #expect(plan.unhideableIdentifiers == ["com.apple.menuextra.focusmodes"])
        #expect(plan.concealedBundleIDs.isEmpty)
    }

    @Test func itemsWithoutBundleCannotBeHidden() {
        let plan = VisibilityPlan.make(
            entries: [entry(nil, .hidden, id: "x.item")],
            revealed: BarState.collapsed.revealedSections, runningBundleIDs: running, alwaysAllowed: me
        )
        #expect(plan.unhideableIdentifiers == ["x.item"])
        #expect(plan.concealsNothing)
    }

    @Test func systemItemMapping() {
        #expect(SystemMenuExtra.rawValue(forIdentifier: "com.apple.menuextra.battery") == 0)
        #expect(SystemMenuExtra.rawValue(forIdentifier: "com.apple.menuextra.WiFi") == 6)
        #expect(SystemMenuExtra.rawValue(forIdentifier: "com.apple.menuextra.controlcenter") == 8)
        #expect(SystemMenuExtra.rawValue(forIdentifier: "com.apple.menuextra.siri") == nil)
        #expect(SystemMenuExtra.rawValue(forIdentifier: "com.vendor.battery") == nil)
        #expect(SystemMenuExtra.rawValue(forIdentifier: nil) == nil)
        #expect(SystemMenuExtra.isClock(identifier: "com.apple.menuextra.clock"))
        #expect(!SystemMenuExtra.isClock(identifier: "com.apple.menuextra.battery"))
        #expect(!SystemMenuExtra.isClock(identifier: "com.vendor.clock"))
        #expect(!SystemMenuExtra.isClock(identifier: nil))
    }
}

@Suite("Label normalisation")
struct LabelNormalisationTests {
    @Test func digitsCollapse() {
        #expect(MenuBarItemKey.normalizedLabel("CPU 26%") == "CPU #%")
        #expect(MenuBarItemKey.normalizedLabel("Macintosh HD 25% used. 370.9 GB free") == "Macintosh HD #% used. #.# GB free")
        #expect(MenuBarItemKey.normalizedLabel("네이버사전") == "네이버사전")
    }

    @Test func liveValuesKeepIdentity() {
        let a = MenuBarItemKey(ownerBundleID: "x", ownerName: "X", identifier: nil, label: "CPU 26%", ordinal: 0)
        let b = MenuBarItemKey(ownerBundleID: "x", ownerName: "X", identifier: nil, label: "CPU 40%", ordinal: 0)
        #expect(a.stableID == b.stableID)
    }
}
