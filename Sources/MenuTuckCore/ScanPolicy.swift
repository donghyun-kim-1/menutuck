import Foundation

/// Keeps slow or hung apps from slowing every scan down.
///
/// Each Accessibility request to an app that does not answer waits for the messaging timeout, and
/// a scan sends several. An app that took longer than `threshold` is skipped for `cooldown`
/// seconds; its last known items are reused meanwhile.
public struct SlowOwnerCooldown: Sendable {
    public var threshold: TimeInterval
    public var cooldown: TimeInterval
    private var until: [Int32: Date] = [:]

    public init(threshold: TimeInterval = 0.5, cooldown: TimeInterval = 30) {
        self.threshold = threshold
        self.cooldown = cooldown
    }

    public mutating func record(pid: Int32, duration: TimeInterval, at now: Date) {
        if duration > threshold {
            until[pid] = now.addingTimeInterval(cooldown)
        } else {
            until[pid] = nil
        }
    }

    public func isCoolingDown(pid: Int32, at now: Date) -> Bool {
        guard let end = until[pid] else { return false }
        return now < end
    }

    /// Forget processes that no longer exist, so the table cannot grow without bound.
    public mutating func retain(only pids: Set<Int32>) {
        until = until.filter { pids.contains($0.key) }
    }

    public var coolingDownCount: Int { until.count }
}

/// Which processes a scan asks.
public enum ScanScope: Sendable {
    /// Every app that can show menu bar items. Used at launch and when apps launch or quit, the Mac
    /// wakes, displays change, or the user asks.
    case full
    /// Only processes that had items in the last full scan. Enough after expanding, collapsing or
    /// dragging, when only positions change.
    case known

    /// - Parameters:
    ///   - isBackgroundOnly: background-only apps cannot show menu bar items, unless one was seen
    ///     doing so before (some system agents).
    public func includes(pid: Int32, isBackgroundOnly: Bool, knownItemPIDs: Set<Int32>, ownPID: Int32) -> Bool {
        if pid == ownPID { return true }
        switch self {
        case .full: return !isBackgroundOnly || knownItemPIDs.contains(pid)
        case .known: return knownItemPIDs.isEmpty ? !isBackgroundOnly : knownItemPIDs.contains(pid)
        }
    }
}

/// When an item's picture is worth taking again.
public enum ImageRefreshPolicy {
    public static let maxAge: TimeInterval = 600

    public static func needsCapture(lastCapturedAt: Date?, now: Date) -> Bool {
        guard let lastCapturedAt else { return true }
        return now.timeIntervalSince(lastCapturedAt) >= maxAge
    }
}

/// Whether a picture of an item can be trusted. After the bar changes (expand, collapse, a new
/// hiding request) items slide and fade in for a while, and their reported frames can point at
/// whatever is drawn there before they arrive. Pictures taken then are smeared or show something
/// else, and they would stay cached until the item is shown again.
public enum CaptureCheck {
    /// How long the bar takes to settle after a change (measured on macOS 27.2: under a second).
    public static let quietPeriod: TimeInterval = 1.2
    /// Pause between the two shots compared by `isStill`.
    public static let secondShotDelay: TimeInterval = 0.15
    /// An item whose picture keeps changing although its frame stays put (a live graph, an
    /// animated icon) is accepted after this many tries in a row.
    public static let acceptChangingAfter = 3

    public enum Readiness: Equatable, Sendable {
        case ready
        /// Try again after this many seconds.
        case wait(TimeInterval)
    }

    /// - Parameter changes: when the bar last changed in any way (nil: never).
    public static func readiness(changes: [Date?], now: Date) -> Readiness {
        let latest = changes.compactMap { $0 }.max()
        guard let latest else { return .ready }
        let remaining = quietPeriod - now.timeIntervalSince(latest)
        return remaining > 0 ? .wait(remaining) : .ready
    }

    /// Two shots of the same spot, RGBA 8 bits per channel and the same size. A moving or fading
    /// item changes a large part of its pixels in a few frames; a still one changes none.
    public static func isStill(_ first: [UInt8], _ second: [UInt8],
                               pixelThreshold: Int = 24, maxChangedFraction: Double = 0.02) -> Bool {
        guard first.count == second.count, first.count >= 4 else { return false }
        var changed = 0
        var index = 0
        while index + 3 < first.count {
            var difference = 0
            for channel in 0..<4 {
                difference = max(difference, abs(Int(first[index + channel]) - Int(second[index + channel])))
            }
            if difference > pixelThreshold { changed += 1 }
            index += 4
        }
        return Double(changed) / Double(first.count / 4) <= maxChangedFraction
    }

    /// A picture with the background removed must keep something: an empty one means the item was
    /// not drawn where its frame said. RGBA 8 bits per channel.
    public static func hasContent(_ pixels: [UInt8], minimumFraction: Double = 0.02) -> Bool {
        guard pixels.count >= 4 else { return false }
        var visible = 0
        var index = 3
        while index < pixels.count {
            if pixels[index] > 32 { visible += 1 }
            index += 4
        }
        return Double(visible) / Double(pixels.count / 4) >= minimumFraction
    }

    /// The frame read again after the shots must match the one the crop was cut from.
    public static func isSameFrame(_ before: CGRect, _ after: CGRect, tolerance: CGFloat = 1) -> Bool {
        abs(before.minX - after.minX) <= tolerance && abs(before.minY - after.minY) <= tolerance
            && abs(before.width - after.width) <= tolerance && abs(before.height - after.height) <= tolerance
    }
}
