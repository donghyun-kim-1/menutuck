/// Hiding on macOS 27+, where the system hides menu bar items for us ("assessment mode") given
/// two allow-lists: system items by enum value and everything else by owning app.
///
/// Granularity is the app, not the item: an app is either shown or hidden as a whole.
public struct VisibilityPlan: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var ownerBundleID: String?
        public var identifier: String?
        public var section: MenuBarSection

        public init(ownerBundleID: String?, identifier: String?, section: MenuBarSection) {
            self.ownerBundleID = ownerBundleID
            self.identifier = identifier
            self.section = section
        }
    }

    /// Apps whose items stay visible.
    public var allowedBundleIDs: Set<String>
    /// MenuBarClientCore system item values that stay visible.
    public var allowedSystemItems: Set<Int>
    /// Apps that are hidden.
    public var concealedBundleIDs: Set<String>
    /// Apps with items on both sides of a divider. They cannot be split, so they stay visible.
    public var splitBundleIDs: Set<String>
    /// Concealed items the system cannot hide individually (no owning app, or an Apple extra
    /// that is not one of the system item values). They stay visible.
    public var unhideableIdentifiers: Set<String>

    /// True when nothing would be hidden, so no assertion is needed at all.
    public var concealsNothing: Bool {
        concealedBundleIDs.isEmpty && allowedSystemItems.count == SystemMenuExtra.allRawValues.count
    }

    /// - Parameters:
    ///   - entries: every scanned item with its section.
    ///   - revealed: sections the current bar state shows.
    ///   - runningBundleIDs: every running app. Apps MenuTuck has not placed in a concealed section
    ///     stay allowed, so an item that Accessibility missed never disappears by accident.
    ///   - alwaysAllowed: apps that must never be hidden (MenuTuck itself).
    public static func make(
        entries: [Entry], revealed: Set<MenuBarSection>, runningBundleIDs: Set<String>, alwaysAllowed: Set<String>
    ) -> VisibilityPlan {
        var shownBundles = Set<String>()
        var hiddenBundles = Set<String>()
        var hiddenSystem = Set<Int>()
        var shownSystem = Set<Int>()
        var unhideable = Set<String>()

        for entry in entries {
            let isShown = revealed.contains(entry.section)
            if let raw = SystemMenuExtra.rawValue(forIdentifier: entry.identifier) {
                if isShown { shownSystem.insert(raw) } else { hiddenSystem.insert(raw) }
                continue
            }
            let isAppleExtra = entry.identifier?.lowercased().hasPrefix("com.apple.menuextra.") == true
            guard let bundle = entry.ownerBundleID, !bundle.isEmpty, !isAppleExtra,
                  bundle != SystemMenuExtra.agentBundleID
            else {
                if !isShown { unhideable.insert(entry.identifier ?? entry.ownerBundleID ?? "?") }
                continue
            }
            if isShown { shownBundles.insert(bundle) } else { hiddenBundles.insert(bundle) }
        }

        let split = hiddenBundles.intersection(shownBundles)
        let concealed = hiddenBundles.subtracting(shownBundles).subtracting(alwaysAllowed)
        let allowed = runningBundleIDs.union(shownBundles).union(alwaysAllowed).subtracting(concealed)
        // A system item stays visible unless every entry for it is concealed.
        let systemAllowed = SystemMenuExtra.allRawValues.subtracting(hiddenSystem.subtracting(shownSystem))
        return VisibilityPlan(
            allowedBundleIDs: allowed, allowedSystemItems: systemAllowed, concealedBundleIDs: concealed,
            splitBundleIDs: split, unhideableIdentifiers: unhideable
        )
    }
}

/// Apple's own menu extras that assessment mode addresses by number. Values were read from
/// MenuBarClientCore's `MBSystemItemIdentifier` on macOS 27.2.
public enum SystemMenuExtra {
    public static let agentBundleID = "com.apple.MenuBarAgent"

    static let rawValuesBySuffix: [String: Int] = [
        "battery": 0,
        "bluetooth": 1,
        "clock": 2,
        "display": 3, "displays": 3,
        "keyboard": 4, "keyboardbrightness": 4,
        "volume": 5, "sound": 5,
        "wifi": 6, "airport": 6,
        "screenmirroring": 7,
        "controlcenter": 8,
    ]

    public static let allRawValues: Set<Int> = Set(0...8)

    public static func rawValue(forIdentifier identifier: String?) -> Int? {
        guard let id = identifier?.lowercased() else { return nil }
        let prefix = "com.apple.menuextra."
        guard id.hasPrefix(prefix) else { return nil }
        return rawValuesBySuffix[String(id.dropFirst(prefix.count))]
    }

    /// The clock, whose click opens Notification Center.
    public static func isClock(identifier: String?) -> Bool {
        rawValue(forIdentifier: identifier) == rawValuesBySuffix["clock"]
    }
}
