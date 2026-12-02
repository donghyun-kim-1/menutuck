import CoreGraphics
import Testing
@testable import MenuTuckCore

@Suite("BarState")
struct BarStateTests {
    @Test func revealedSections() {
        #expect(BarState.collapsed.revealedSections == [.visible])
        #expect(BarState.expanded.revealedSections == [.visible, .hidden])
        #expect(BarState.expandedAll.revealedSections == Set(MenuBarSection.allCases))
    }

    @Test func toggling() {
        #expect(BarState.collapsed.toggled == .expanded)
        #expect(BarState.expanded.toggled == .collapsed)
        #expect(BarState.expandedAll.toggled == .collapsed)
    }

    @Test func revealingPicksSmallestState() {
        #expect(BarState.revealing(.visible) == .collapsed)
        #expect(BarState.revealing(.hidden) == .expanded)
        #expect(BarState.revealing(.alwaysHidden) == .expandedAll)
    }

    @Test func dividerLengthsWithAlwaysHidden() {
        let m = DividerMetrics(visibleLength: 14, hidingLength: 10_000)
        #expect(BarState.collapsed.dividerLengths(alwaysHiddenEnabled: true, metrics: m) == (10_000, 10_000))
        #expect(BarState.expanded.dividerLengths(alwaysHiddenEnabled: true, metrics: m) == (14, 10_000))
        #expect(BarState.expandedAll.dividerLengths(alwaysHiddenEnabled: true, metrics: m) == (14, 14))
    }

    @Test func dividerLengthsWithoutAlwaysHidden() {
        let lengths = BarState.expandedAll.dividerLengths(alwaysHiddenEnabled: false)
        #expect(lengths.hidden == DividerMetrics().visibleLength)
        #expect(lengths.alwaysHidden == nil)
    }
}

@Suite("Section classification and layout validation")
struct LayoutTests {
    // y = 0, height 24, typical menu bar row.
    func rect(_ x: CGFloat, _ w: CGFloat) -> CGRect { CGRect(x: x, y: 0, width: w, height: 24) }

    var shownLayout: ControlItemLayout {
        ControlItemLayout(frames: .init(toggle: rect(1500, 24), hiddenDivider: rect(1300, 14), alwaysHiddenDivider: rect(1100, 14)))
    }

    @Test func classifiesByDividerPositions() {
        let layout = shownLayout
        #expect(layout.section(ofItemFrame: rect(1600, 30)) == .visible)  // right of toggle
        #expect(layout.section(ofItemFrame: rect(1400, 30)) == .visible)  // between divider and toggle
        #expect(layout.section(ofItemFrame: rect(1200, 30)) == .hidden)
        #expect(layout.section(ofItemFrame: rect(1000, 30)) == .alwaysHidden)
    }

    @Test func classifiesWhileDividersAreHiding() {
        // Collapsed: dividers are ~5,000 pt wide and extend far left; hidden items are off screen.
        let layout = ControlItemLayout(frames: .init(
            toggle: rect(1500, 24), hiddenDivider: rect(1500 - 5016, 5016), alwaysHiddenDivider: rect(-3516 - 5016, 5016)
        ))
        #expect(layout.section(ofItemFrame: rect(1600, 30)) == .visible)
        #expect(layout.section(ofItemFrame: rect(-3560, 30)) == .hidden)
        #expect(layout.section(ofItemFrame: rect(-8600, 30)) == .alwaysHidden)
    }

    @Test func classifiesWhenDividerIsReportedGrowingRightwards() {
        // Observed on macOS 27.2: collapsed hidden divider at x=961 with width 5002, while the
        // toggle and neighbouring items keep their frames.
        let layout = ControlItemLayout(frames: .init(
            toggle: rect(991, 24), hiddenDivider: rect(961, 5002), alwaysHiddenDivider: rect(931, 5002)
        ))
        #expect(layout.validate(alwaysHiddenEnabled: true).isEmpty)
        #expect(layout.section(ofItemFrame: rect(1021, 32)) == .visible)
        #expect(layout.section(ofItemFrame: rect(940, 18)) == .hidden)
        #expect(layout.section(ofItemFrame: rect(880, 30)) == .alwaysHidden)
    }

    @Test func validLayoutHasNoIssues() {
        #expect(shownLayout.validate(alwaysHiddenEnabled: true).isEmpty)
    }

    @Test func detectsDividerRightOfToggle() {
        let layout = ControlItemLayout(frames: .init(toggle: rect(1300, 24), hiddenDivider: rect(1500, 14)))
        let issues = layout.validate(alwaysHiddenEnabled: false)
        #expect(issues == [.hiddenDividerRightOfToggle])
        #expect(issues[0].blocksCollapse)
    }

    @Test func detectsAlwaysHiddenOrderOnlyWhenEnabled() {
        let layout = ControlItemLayout(frames: .init(toggle: rect(1500, 24), hiddenDivider: rect(1100, 14), alwaysHiddenDivider: rect(1300, 14)))
        #expect(layout.validate(alwaysHiddenEnabled: true) == [.alwaysHiddenDividerRightOfHiddenDivider])
        #expect(layout.validate(alwaysHiddenEnabled: false).isEmpty)
        #expect(!LayoutIssue.alwaysHiddenDividerRightOfHiddenDivider.blocksCollapse)
    }

    @Test func alwaysHiddenDividerBehindNotch() {
        // Toggle and hidden divider on screen, the always-hidden divider dropped by macOS.
        let layout = ControlItemLayout(frames: .init(toggle: rect(-533, 24), hiddenDivider: rect(-639, 16)))
        let issues = layout.validate(alwaysHiddenEnabled: true)
        #expect(issues == [.alwaysHiddenDividerNotVisible])
        #expect(!issues[0].blocksCollapse)
        #expect(layout.validate(alwaysHiddenEnabled: false).isEmpty)
        let left = rect(-700, 24)
        // A remembered always-hidden app is not demoted to hidden; others measure as usual.
        #expect(layout.section(ofItemFrame: left, remembered: .alwaysHidden, alwaysHiddenEnabled: true) == .alwaysHidden)
        #expect(layout.section(ofItemFrame: left, remembered: .visible, alwaysHiddenEnabled: true) == .hidden)
        #expect(layout.section(ofItemFrame: left, remembered: nil, alwaysHiddenEnabled: true) == .hidden)
        #expect(layout.section(ofItemFrame: left, remembered: .alwaysHidden, alwaysHiddenEnabled: false) == .hidden)
        #expect(layout.section(ofItemFrame: rect(-400, 24), remembered: .alwaysHidden, alwaysHiddenEnabled: true) == .visible)
        // With the divider on screen, measurement wins.
        #expect(shownLayout.section(ofItemFrame: rect(1600, 30), remembered: .alwaysHidden, alwaysHiddenEnabled: true) == .visible)
    }

    @Test func measuringNeedsToggleAndHiddenDivider() {
        #expect(ControlItemFrames(toggle: rect(-533, 24), hiddenDivider: rect(-639, 16)).canMeasureSections)
        #expect(!ControlItemFrames(toggle: rect(-533, 24)).canMeasureSections)
        #expect(!ControlItemFrames(hiddenDivider: rect(-639, 16)).canMeasureSections)
        #expect(!ControlItemFrames().canMeasureSections)
    }

    @Test func unknownPositionsAreReported() {
        #expect(ControlItemLayout(frames: .init()).validate(alwaysHiddenEnabled: true) == [.controlItemsNotLocated])
    }

    @Test func classifyControlItemsByIdentifier() {
        let frames = ControlItemRole.classify([
            ("MenuTuck.alwaysHiddenDivider", rect(1600, 14)),  // identifier beats position
            ("MenuTuck.toggle", rect(1000, 24)),
            ("MenuTuck.hiddenDivider", rect(1200, 14)),
        ])
        #expect(frames.toggle == rect(1000, 24))
        #expect(frames.hiddenDivider == rect(1200, 14))
        #expect(frames.alwaysHiddenDivider == rect(1600, 14))
    }

    @Test func classifyRightwardWideDividersByLeftEdge() {
        let frames = ControlItemRole.classify([(nil, rect(961, 5002)), (nil, rect(991, 24)), (nil, rect(931, 5002))])
        #expect(frames.toggle == rect(991, 24))
        #expect(frames.hiddenDivider == rect(961, 5002))
        #expect(frames.alwaysHiddenDivider == rect(931, 5002))
    }

    @Test func classifyControlItemsByLeftEdgeWhenUnidentified() {
        // The wide hiding divider starts far left but ends just left of the toggle.
        let frames = ControlItemRole.classify([
            (nil, rect(-3516, 5016)),
            (nil, rect(1500, 24)),
            (nil, rect(-8600, 5016)),
        ])
        #expect(frames.toggle == rect(1500, 24))
        #expect(frames.hiddenDivider == rect(-3516, 5016))
        #expect(frames.alwaysHiddenDivider == rect(-8600, 5016))
    }

    @Test func roleIdentifiersRoundTrip() {
        for role in ControlItemRole.allCases {
            #expect(ControlItemRole(identifier: role.identifier) == role)
        }
        #expect(ControlItemRole(identifier: "com.other.app") == nil)
        #expect(ControlItemRole(identifier: nil) == nil)
    }
}
