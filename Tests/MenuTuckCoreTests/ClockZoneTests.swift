import CoreGraphics
import Testing
@testable import MenuTuckCore

@Suite("Clock zone")
struct ClockZoneTests {
    // Two displays as measured on macOS 27.2: a 2560-wide main display and a built-in one to its
    // left and lower (global top-left coordinates).
    private let main = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    private let builtIn = CGRect(x: -1728, y: 427, width: 1728, height: 1117)
    private let clock = CGRect(x: 2396, y: 4, width: 141, height: 22)
    private let barHeight: CGFloat = 30
    private var screens: [CGRect] { [main, builtIn] }
    private var zone: ClockZone { ClockZone(clock: clock, screen: main)! }

    @Test func clockAndCornerAreInside() {
        #expect(zone.contains(CGPoint(x: 2450, y: 15), screens: screens, menuBarHeight: barHeight))  // on the clock
        #expect(zone.contains(CGPoint(x: 2559, y: 0), screens: screens, menuBarHeight: barHeight))   // the corner
        #expect(zone.contains(CGPoint(x: 2560, y: 29), screens: screens, menuBarHeight: barHeight))  // right edge
    }

    @Test func elsewhereIsOutside() {
        #expect(!zone.contains(CGPoint(x: 2380, y: 15), screens: screens, menuBarHeight: barHeight))  // left of the clock
        #expect(!zone.contains(CGPoint(x: 2450, y: 40), screens: screens, menuBarHeight: barHeight))  // below the bar
        #expect(!zone.contains(CGPoint(x: 2450, y: 600), screens: screens, menuBarHeight: barHeight))
    }

    @Test func otherDisplaysUseTheSameInset() {
        // The built-in display's right edge is at x = 0.
        #expect(zone.contains(CGPoint(x: -1, y: 427), screens: screens, menuBarHeight: barHeight))
        #expect(zone.contains(CGPoint(x: -100, y: 440), screens: screens, menuBarHeight: barHeight))
        #expect(!zone.contains(CGPoint(x: -300, y: 440), screens: screens, menuBarHeight: barHeight))
        let centre = zone.clockCentre(near: CGPoint(x: -1, y: 427), screens: screens, menuBarHeight: barHeight)
        #expect(centre == CGPoint(x: -1728 + 1728 - 2560 + 2466.5, y: 427 + 15))
    }

    @Test func clockCentreOnItsOwnDisplay() {
        #expect(zone.clockCentre(near: CGPoint(x: 2559, y: 0), screens: screens, menuBarHeight: barHeight) == CGPoint(x: 2466.5, y: 15))
        #expect(zone.clockCentre(near: CGPoint(x: 100, y: 600), screens: screens, menuBarHeight: barHeight) == nil)
    }

    @Test func implausibleClockIsRefused() {
        #expect(ClockZone(clock: CGRect(x: 100, y: 4, width: 141, height: 22), screen: main) == nil)
        #expect(ClockZone(clock: .zero, screen: main) == nil)
    }

    @Test func pointerNearTheClock() {
        let near = { (x: CGFloat, y: CGFloat) in zone.isNear(CGPoint(x: x, y: y), screens: screens, menuBarHeight: barHeight, margin: 120) }
        #expect(near(2450, 15))       // on the clock
        #expect(near(2300, 15))       // a little left of it
        #expect(near(2450, 100))      // just below the bar
        #expect(near(-100, 440))      // the built-in display's clock area
        #expect(!near(2100, 15))      // far left
        #expect(!near(2450, 300))     // far below
    }
}
