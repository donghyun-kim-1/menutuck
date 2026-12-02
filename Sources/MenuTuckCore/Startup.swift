import Foundation

/// When it is safe to collapse after launch.
///
/// Right after launch (especially at login) other apps are still adding their items and the control
/// items may not be measurable yet. Collapsing on such a scan hides too little, and with assessment
/// mode the positions are not re-measured until the user expands again. So MenuTuck stays expanded
/// and rescans until the layout is complete and the same twice in a row.
public enum StartupReadiness {
    /// What one scan saw, reduced to what decides hiding: the control items, and which app is in
    /// which section (labels can change between scans; apps and sections do not).
    public struct Snapshot: Equatable, Sendable {
        public var controlsLocated: Bool
        /// The always-hidden section is on but its divider is not on screen (behind a notch, or
        /// not added yet). Hiding still works from the toggle and the hidden divider.
        public var alwaysHiddenDividerMissing: Bool
        public var blockingIssue: Bool
        public var placements: Set<String>

        public init(controlsLocated: Bool, alwaysHiddenDividerMissing: Bool = false, blockingIssue: Bool,
                    placements: Set<String>) {
            self.controlsLocated = controlsLocated
            self.alwaysHiddenDividerMissing = alwaysHiddenDividerMissing
            self.blockingIssue = blockingIssue
            self.placements = placements
        }

        /// - Parameter items: (owner, section) of every scanned item; owner is the bundle ID or the
        ///   app name.
        public init(controls: ControlItemFrames, issues: [LayoutIssue], alwaysHiddenEnabled: Bool,
                    items: [(owner: String, section: MenuBarSection)]) {
            controlsLocated = controls.toggle != nil && controls.hiddenDivider != nil
            alwaysHiddenDividerMissing = alwaysHiddenEnabled && controls.alwaysHiddenDivider == nil
            blockingIssue = issues.contains { $0 == .controlItemsNotLocated || $0.blocksCollapse }
            placements = Set(items.map { "\($0.owner)|\($0.section.rawValue)" })
        }

        public var isUsable: Bool { controlsLocated && !blockingIssue }
    }

    public enum Decision: Equatable, Sendable {
        /// Layout complete and stable: collapse.
        case collapse
        /// Not ready yet: stay expanded and scan again after this many seconds.
        case retry(after: TimeInterval)
        /// Out of time but the layout is usable: collapse with what is known (plus remembered apps).
        case collapseBestEffort
        /// Out of time and the control items cannot be trusted: stay expanded.
        case stayExpanded
    }

    /// Give up waiting after this long.
    public static let deadline: TimeInterval = 20

    /// With the always-hidden divider missing, wait at least this long before collapsing: right
    /// after login it may simply not be there yet. On a display with a notch it never appears.
    public static let missingAlwaysHiddenDividerWait: TimeInterval = 4

    /// Waits between scans, growing (later attempts reuse the last one).
    static let retryDelays: [TimeInterval] = [0.4, 0.8, 1.2, 2, 3]

    /// - Parameters:
    ///   - current: the scan just finished.
    ///   - previous: the scan before it, if any.
    ///   - attempt: 1 for the first scan.
    ///   - elapsed: seconds since the first scan started.
    public static func decide(current: Snapshot, previous: Snapshot?, attempt: Int, elapsed: TimeInterval) -> Decision {
        if current.isUsable, let previous, previous == current,
           !current.alwaysHiddenDividerMissing || elapsed >= missingAlwaysHiddenDividerWait
        { return .collapse }
        if elapsed >= deadline { return current.isUsable ? .collapseBestEffort : .stayExpanded }
        let delay = retryDelays[min(max(attempt - 1, 0), retryDelays.count - 1)]
        return .retry(after: min(delay, max(deadline - elapsed, 0.1)))
    }
}

/// The section each app was last measured in, kept across launches so a scan that misses an app
/// (still starting, or hidden by the system and silent to Accessibility) still hides it.
public final class SectionMemoryStore {
    public static let key = "MenuTuck.appSections.v1"
    /// Bounded so apps that were removed long ago do not pile up.
    public static let capacity = 300

    private let store: KeyValueStore

    public init(store: KeyValueStore) { self.store = store }

    public func load() -> [String: MenuBarSection] {
        guard let data = store.data(forKey: Self.key),
              let raw = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return raw.compactMapValues(MenuBarSection.init(rawValue:))
    }

    public func save(_ sections: [String: MenuBarSection]) {
        var raw = sections.mapValues(\.rawValue)
        if raw.count > Self.capacity {
            // Keep the concealed ones first: forgetting a visible app costs nothing.
            let visible = MenuBarSection.visible.rawValue
            let ordered = raw.sorted { a, b in
                (a.value == visible) == (b.value == visible) ? a.key < b.key : b.value == visible
            }
            raw = Dictionary(uniqueKeysWithValues: ordered.prefix(Self.capacity).map { ($0.key, $0.value) })
        }
        store.set(try? JSONEncoder().encode(raw), forKey: Self.key)
    }

    public func clear() { store.set(nil, forKey: Self.key) }
}
