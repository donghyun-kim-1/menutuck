import CoreGraphics

/// The part of the menu bar whose click opens Notification Center: the clock and the strip right
/// of it, up to the screen's corner. Every display's menu bar has its own clock at the same distance
/// from that display's right edge, so one measured clock places the zone on all of them.
///
/// All rectangles and points use global top-left coordinates (as Accessibility and CGEvent do).
public struct ClockZone: Equatable, Sendable {
    /// Distance from the right edge of the screen to the clock's left edge.
    public var insetFromRight: CGFloat
    /// The clock's centre, relative to its screen's top-right corner.
    public var centreOffset: CGVector

    /// - Parameters:
    ///   - clock: the clock's frame.
    ///   - screen: the frame of the screen that shows that clock.
    public init?(clock: CGRect, screen: CGRect) {
        let inset = screen.maxX - clock.minX
        // A clock further in than half the screen is not where the system puts it: refuse.
        guard clock.width > 0, inset > 0, inset <= screen.width / 2, clock.minY >= screen.minY else { return nil }
        insetFromRight = inset
        centreOffset = CGVector(dx: clock.midX - screen.maxX, dy: clock.midY - screen.minY)
    }

    /// The screen whose menu bar `point` is in, if any.
    public static func screen(containing point: CGPoint, screens: [CGRect], menuBarHeight: CGFloat) -> CGRect? {
        screens.first { screen in
            point.x >= screen.minX && point.x <= screen.maxX
                && point.y >= screen.minY && point.y < screen.minY + menuBarHeight
        }
    }

    /// Whether a click at `point` lands on the clock or between it and the screen's right edge.
    public func contains(_ point: CGPoint, screens: [CGRect], menuBarHeight: CGFloat) -> Bool {
        guard let screen = Self.screen(containing: point, screens: screens, menuBarHeight: menuBarHeight) else { return false }
        return point.x >= screen.maxX - insetFromRight
    }

    /// Whether `point` is in the zone or within `margin` of it (left of it, or below the bar): the
    /// pointer is on its way to the clock.
    public func isNear(_ point: CGPoint, screens: [CGRect], menuBarHeight: CGFloat, margin: CGFloat) -> Bool {
        screens.contains { screen in
            point.x >= screen.maxX - insetFromRight - margin && point.x <= screen.maxX
                && point.y >= screen.minY && point.y < screen.minY + menuBarHeight + margin
        }
    }

    /// The centre of the clock in the menu bar `point` is in (where a replayed click goes).
    public func clockCentre(near point: CGPoint, screens: [CGRect], menuBarHeight: CGFloat) -> CGPoint? {
        guard let screen = Self.screen(containing: point, screens: screens, menuBarHeight: menuBarHeight) else { return nil }
        return CGPoint(x: screen.maxX + centreOffset.dx, y: screen.minY + centreOffset.dy)
    }
}
