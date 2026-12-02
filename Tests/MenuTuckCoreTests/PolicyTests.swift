import CoreGraphics
import Foundation
import Testing
@testable import MenuTuckCore

@Suite("Auto-hide policy")
struct AutoHidePolicyTests {
    let start = Date(timeIntervalSinceReferenceDate: 1_000)

    func context(after seconds: TimeInterval, delay: TimeInterval = 10, mouse: Bool = false,
                 menu: Bool = false, interacting: Bool = false) -> AutoHidePolicy.Context
    {
        .init(revealedAt: start, now: start.addingTimeInterval(seconds), delay: delay,
              isMouseInMenuBar: mouse, isMenuOpen: menu, isInteractingWithMenuTuck: interacting)
    }

    @Test func disabledWhenDelayIsZero() {
        #expect(AutoHidePolicy.decide(context(after: 100, delay: 0)) == .never)
    }

    @Test func waitsForRemainingTime() {
        #expect(AutoHidePolicy.decide(context(after: 3)) == .checkAgain(after: 7))
    }

    @Test func hidesWhenExpired() {
        #expect(AutoHidePolicy.decide(context(after: 10)) == .hideNow)
        #expect(AutoHidePolicy.decide(context(after: 25)) == .hideNow)
    }

    @Test(arguments: [(true, false, false), (false, true, false), (false, false, true)])
    func postponesWhileUserIsBusy(mouse: Bool, menu: Bool, interacting: Bool) {
        let decision = AutoHidePolicy.decide(context(after: 60, mouse: mouse, menu: menu, interacting: interacting))
        #expect(decision == .checkAgain(after: AutoHidePolicy.busyRecheckInterval))
    }
}

@Suite("Menu bar hit test")
struct MenuBarHitTestTests {
    @Test func emptySpace() {
        #expect(MenuBarHitTest.isEmptySpace(found: false, role: nil))
        #expect(MenuBarHitTest.isEmptySpace(found: true, role: "AXMenuBar"))
        #expect(MenuBarHitTest.isEmptySpace(found: true, role: nil))
    }

    @Test func itemsAndMenusAreNotEmpty() {
        #expect(!MenuBarHitTest.isEmptySpace(found: true, role: "AXMenuBarItem"))
        #expect(!MenuBarHitTest.isEmptySpace(found: true, role: "AXMenuExtra"))
        #expect(!MenuBarHitTest.isEmptySpace(found: true, role: "AXButton"))
        #expect(!MenuBarHitTest.isEmptySpace(found: true, role: "AXGroup"))
    }
}

@Suite("Menu activity detection")
struct MenuActivityTests {
    let me: Int32 = 42
    func detect(_ windows: [MenuActivityDetector.Window]) -> Bool {
        MenuActivityDetector.isMenuOpen(windows: windows, popUpMenuLayer: 101, menuBarHeight: 37, excludingPID: me)
    }

    @Test func openMenuBelowMenuBarCounts() {
        #expect(detect([.init(ownerPID: 7, layer: 101, bounds: CGRect(x: 900, y: 37, width: 220, height: 300))]))
    }

    @Test func ignoresBarChromeOwnWindowsAndOrdinaryWindows() {
        #expect(!detect([
            .init(ownerPID: 7, layer: 103, bounds: CGRect(x: 1700, y: 0, width: 60, height: 21)),   // lives in the bar
            .init(ownerPID: me, layer: 101, bounds: CGRect(x: 900, y: 40, width: 200, height: 200)), // our own panel
            .init(ownerPID: 7, layer: 0, bounds: CGRect(x: 0, y: 40, width: 800, height: 600)),      // normal window
            .init(ownerPID: 7, layer: 101, bounds: CGRect(x: 0, y: 40, width: 10, height: 10)),      // too small
            .init(ownerPID: 7, layer: 101, bounds: CGRect(x: 0, y: 40, width: 200, height: 200), isOnScreen: false),
        ]))
    }
}

@Suite("Drag plans")
struct DragPlanTests {
    func rect(_ x: CGFloat, _ w: CGFloat) -> CGRect { CGRect(x: x, y: 2, width: w, height: 22) }
    var controls: ControlItemFrames {
        .init(toggle: rect(1500, 24), hiddenDivider: rect(1300, 14), alwaysHiddenDivider: rect(1100, 14))
    }

    @Test func visibleToHiddenDropsLeftOfHiddenDivider() throws {
        let plan = try DragPlan.make(itemFrame: rect(1400, 30), from: .visible, to: .hidden, controls: controls, steps: 4)
        #expect(plan.start == CGPoint(x: 1415, y: 13))
        #expect(plan.end == CGPoint(x: 1300 - DragPlan.dropInset, y: 13))
        #expect(plan.waypoints.count == 4)
        #expect(plan.waypoints.last == plan.end)
        #expect(plan.waypoints.allSatisfy { $0.y == 13 })
    }

    @Test func targetsForEveryMove() throws {
        let item = rect(1200, 30)
        #expect(try DragPlan.make(itemFrame: item, from: .hidden, to: .visible, controls: controls).end.x == 1314 + DragPlan.dropInset)
        #expect(try DragPlan.make(itemFrame: item, from: .hidden, to: .alwaysHidden, controls: controls).end.x == 1100 - DragPlan.dropInset)
        #expect(try DragPlan.make(itemFrame: rect(1000, 30), from: .alwaysHidden, to: .hidden, controls: controls).end.x == 1114 + DragPlan.dropInset)
    }

    @Test func refusesNoOpMissingAndWideDividers() {
        #expect(throws: DragPlan.Failure.alreadyInSection) {
            try DragPlan.make(itemFrame: rect(1400, 30), from: .visible, to: .visible, controls: controls)
        }
        #expect(throws: DragPlan.Failure.missingDivider(.alwaysHidden)) {
            try DragPlan.make(itemFrame: rect(1400, 30), from: .visible, to: .alwaysHidden,
                              controls: .init(toggle: rect(1500, 24), hiddenDivider: rect(1300, 14)))
        }
        #expect(throws: DragPlan.Failure.dividersNotRevealed) {
            try DragPlan.make(itemFrame: rect(1400, 30), from: .visible, to: .hidden,
                              controls: .init(toggle: rect(1500, 24), hiddenDivider: rect(-3516, 5016)))
        }
    }
}

@Suite("Capture geometry")
struct CaptureGeometryTests {
    let strip = CGRect(x: 0, y: 0, width: 1920, height: 37)

    @Test func cropsAtBackingScale() {
        let crop = CaptureGeometry.cropRect(itemFrame: CGRect(x: 100, y: 0, width: 30, height: 37), stripRect: strip, scale: 2)
        #expect(crop == CGRect(x: 200, y: 0, width: 60, height: 74))
    }

    @Test func handlesSecondaryDisplayOffsets() {
        let left = CGRect(x: -1440, y: -200, width: 1440, height: 24)
        let crop = CaptureGeometry.cropRect(itemFrame: CGRect(x: -100, y: -200, width: 20, height: 24), stripRect: left, scale: 1)
        #expect(crop == CGRect(x: 1340, y: 0, width: 20, height: 24))
    }

    @Test func refusesOffscreenItems() {
        #expect(CaptureGeometry.cropRect(itemFrame: CGRect(x: -3560, y: 0, width: 30, height: 37), stripRect: strip, scale: 2) == nil)
        #expect(CaptureGeometry.cropRect(itemFrame: CGRect(x: 1910, y: 0, width: 30, height: 37), stripRect: strip, scale: 2) == nil)
        #expect(CaptureGeometry.cropRect(itemFrame: .zero, stripRect: strip, scale: 2) == nil)
    }

    @Test func menuBarHeightFromScreenFrames() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        #expect(CaptureGeometry.menuBarHeight(screenFrame: screen, visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945)) == 37)
        #expect(CaptureGeometry.menuBarHeight(screenFrame: screen, visibleFrame: screen, fallback: 24) == 24)
    }
}
