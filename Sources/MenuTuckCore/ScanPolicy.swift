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
