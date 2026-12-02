import CoreGraphics
import Foundation

/// When to put revealed items away again.
public enum AutoHidePolicy {
    public struct Context: Equatable, Sendable {
        public var revealedAt: Date
        public var now: Date
        /// Seconds to wait; zero or less turns auto-hide off.
        public var delay: TimeInterval
        public var isMouseInMenuBar: Bool
        public var isMenuOpen: Bool
        /// The user is interacting with MenuTuck itself (floating bar or settings).
        public var isInteractingWithMenuTuck: Bool

        public init(
            revealedAt: Date, now: Date, delay: TimeInterval,
            isMouseInMenuBar: Bool = false, isMenuOpen: Bool = false, isInteractingWithMenuTuck: Bool = false
        ) {
            self.revealedAt = revealedAt
            self.now = now
            self.delay = delay
            self.isMouseInMenuBar = isMouseInMenuBar
            self.isMenuOpen = isMenuOpen
            self.isInteractingWithMenuTuck = isInteractingWithMenuTuck
        }
    }

    public enum Decision: Equatable, Sendable {
        case hideNow
        case checkAgain(after: TimeInterval)
        case never
    }

    /// How often to re-check while the user is busy in the menu bar.
    public static let busyRecheckInterval: TimeInterval = 1

    public static func decide(_ c: Context) -> Decision {
        guard c.delay > 0 else { return .never }
        if c.isMenuOpen || c.isMouseInMenuBar || c.isInteractingWithMenuTuck {
            return .checkAgain(after: busyRecheckInterval)
        }
        let elapsed = c.now.timeIntervalSince(c.revealedAt)
        if elapsed >= c.delay { return .hideNow }
        return .checkAgain(after: c.delay - elapsed)
    }
}

/// Decides whether a click in the menu bar landed on empty space (nothing to press there), from the
/// Accessibility element found at the click point.
public enum MenuBarHitTest {
    /// - Parameters:
    ///   - found: whether Accessibility returned an element at the point.
    ///   - role: that element's AXRole.
    public static func isEmptySpace(found: Bool, role: String?) -> Bool {
        guard found, let role else { return true }
        // Only the bar itself counts. Wrapper groups and windows can belong to a real item.
        return role == "AXMenuBar"
    }
}

/// Detects an open menu or popover from a window-list snapshot, so items are not hidden
/// out from under the user.
public enum MenuActivityDetector {
    public struct Window: Equatable, Sendable {
        public var ownerPID: Int32
        public var layer: Int
        public var bounds: CGRect
        public var isOnScreen: Bool

        public init(ownerPID: Int32, layer: Int, bounds: CGRect, isOnScreen: Bool = true) {
            self.ownerPID = ownerPID
            self.layer = layer
            self.bounds = bounds
            self.isOnScreen = isOnScreen
        }
    }

    /// - Parameters:
    ///   - popUpMenuLayer: `CGWindowLevelForKey(.popUpMenuWindow)` (101 on current macOS).
    ///   - menuBarHeight: windows that live inside the menu bar strip are bar chrome, not menus.
    public static func isMenuOpen(
        windows: [Window], popUpMenuLayer: Int, menuBarHeight: CGFloat, excludingPID: Int32
    ) -> Bool {
        windows.contains { w in
            w.isOnScreen
                && w.ownerPID != excludingPID
                && w.layer >= popUpMenuLayer
                && w.layer < popUpMenuLayer + 100
                && w.bounds.minY >= menuBarHeight - 1
                && w.bounds.width >= 40
                && w.bounds.height >= 20
        }
    }
}

/// A Command-drag that moves a menu bar item across a divider. macOS lets the user rearrange
/// status items by ⌘-dragging; MenuTuck replays that gesture.
public struct DragPlan: Equatable, Sendable {
    public var start: CGPoint
    public var end: CGPoint
    /// Intermediate drag positions, ending at `end`.
    public var waypoints: [CGPoint]

    public enum Failure: Error, Equatable, Sendable {
        case alreadyInSection
        case missingDivider(MenuBarSection)
        /// A divider is still wide (hiding); everything must be shown before dragging.
        case dividersNotRevealed
    }

    /// Dividers wider than this are in their hiding state.
    public static let revealedDividerMaxWidth: CGFloat = 60
    /// How far past a divider edge to drop.
    public static let dropInset: CGFloat = 3

    public static func make(
        itemFrame: CGRect, from current: MenuBarSection, to target: MenuBarSection,
        controls: ControlItemFrames, steps: Int = 12
    ) throws(Failure) -> DragPlan {
        guard current != target else { throw .alreadyInSection }

        func divider(_ section: MenuBarSection, _ frame: CGRect?) throws(Failure) -> CGRect {
            guard let frame else { throw .missingDivider(section) }
            guard frame.width <= revealedDividerMaxWidth else { throw .dividersNotRevealed }
            return frame
        }

        let x: CGFloat
        switch (current, target) {
        case (_, .visible):
            x = try divider(.hidden, controls.hiddenDivider).maxX + dropInset
        case (.visible, .hidden):
            x = try divider(.hidden, controls.hiddenDivider).minX - dropInset
        case (.alwaysHidden, .hidden):
            x = try divider(.alwaysHidden, controls.alwaysHiddenDivider).maxX + dropInset
        case (_, .alwaysHidden):
            x = try divider(.alwaysHidden, controls.alwaysHiddenDivider).minX - dropInset
        default:
            throw .alreadyInSection
        }

        let start = CGPoint(x: itemFrame.midX, y: itemFrame.midY)
        let end = CGPoint(x: x, y: itemFrame.midY)
        let count = max(1, steps)
        let waypoints = (1...count).map { i -> CGPoint in
            let t = CGFloat(i) / CGFloat(count)
            return CGPoint(x: start.x + (end.x - start.x) * t, y: start.y)
        }
        return DragPlan(start: start, end: end, waypoints: waypoints)
    }
}

/// Geometry for cropping item images out of one capture of a display's menu bar strip.
public enum CaptureGeometry {
    /// The pixel rectangle of `itemFrame` inside an image of `stripRect` captured at `scale`.
    /// Returns nil when the item is not (fully) inside the strip, e.g. while it is hidden off screen.
    public static func cropRect(itemFrame: CGRect, stripRect: CGRect, scale: CGFloat) -> CGRect? {
        guard scale > 0, itemFrame.width > 0, itemFrame.height > 0 else { return nil }
        let tolerance: CGFloat = 1
        guard itemFrame.minX >= stripRect.minX - tolerance,
              itemFrame.maxX <= stripRect.maxX + tolerance,
              itemFrame.minY >= stripRect.minY - tolerance,
              itemFrame.maxY <= stripRect.maxY + tolerance
        else { return nil }
        let clipped = itemFrame.intersection(stripRect)
        return CGRect(
            x: ((clipped.minX - stripRect.minX) * scale).rounded(),
            y: ((clipped.minY - stripRect.minY) * scale).rounded(),
            width: (clipped.width * scale).rounded(),
            height: (clipped.height * scale).rounded()
        )
    }

    /// Height of the menu bar on a screen, from AppKit's bottom-left frames.
    /// Falls back to `fallback` when the menu bar is set to auto-hide (no reserved space).
    public static func menuBarHeight(screenFrame: CGRect, visibleFrame: CGRect, fallback: CGFloat = 37) -> CGFloat {
        let reserved = screenFrame.maxY - visibleFrame.maxY
        return reserved > 0 ? reserved : fallback
    }
}

/// Ignores triggers that arrive too soon after the last state change, so one physical click, or a
/// quick double click landing on a bar that is still re-laying out, changes the state only once.
public struct TriggerDebouncer: Sendable {
    public var interval: TimeInterval
    public private(set) var lastChange: Date?

    public init(interval: TimeInterval = 0.6) { self.interval = interval }

    public mutating func recordChange(at date: Date) { lastChange = date }

    public func allows(at date: Date) -> Bool {
        guard let lastChange else { return true }
        return date.timeIntervalSince(lastChange) >= interval
    }
}
