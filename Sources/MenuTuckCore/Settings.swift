import Foundation

/// User preferences. Decoding tolerates missing and unknown keys so that settings written by an
/// older or newer build still load.
public struct MenuTuckSettings: Codable, Equatable, Sendable {
    /// Seconds before revealed items are hidden again. 0 turns auto-hide off.
    public var autoHideDelay: TimeInterval
    public var alwaysHiddenSectionEnabled: Bool
    /// Clicking the toggle opens the floating bar instead of widening the menu bar.
    public var toggleOpensFloatingBar: Bool
    public var floatingBarIncludesAlwaysHidden: Bool
    /// Capture item images (needs Screen Recording); otherwise app icons are used.
    public var captureItemImages: Bool
    public var toggleHotKey: KeyCombo?
    public var floatingBarHotKey: KeyCombo?
    /// Clicking an empty part of the menu bar shows/hides items. On macOS 27 this matters: while
    /// the system hides items for MenuTuck it also hides MenuTuck's own toggle.
    public var emptyMenuBarClickToggles: Bool
    /// macOS 27 swallows a click on the clock (Notification Center) while it hides apps for
    /// MenuTuck. When on, MenuTuck passes such a click on by withdrawing the request for a moment
    /// (covering the bar with a still picture of it when it may capture the screen).
    public var clockOpensNotificationCenter: Bool

    public static let autoHideDelayRange: ClosedRange<TimeInterval> = 0...120

    public init(
        autoHideDelay: TimeInterval = 10,
        alwaysHiddenSectionEnabled: Bool = true,
        toggleOpensFloatingBar: Bool = false,
        floatingBarIncludesAlwaysHidden: Bool = true,
        captureItemImages: Bool = true,
        // ⌃⌥⌘M
        toggleHotKey: KeyCombo? = KeyCombo(keyCode: 0x2E, modifiers: [.control, .option, .command]),
        // ⌃⌥⌘B
        floatingBarHotKey: KeyCombo? = KeyCombo(keyCode: 0x0B, modifiers: [.control, .option, .command]),
        emptyMenuBarClickToggles: Bool = true,
        clockOpensNotificationCenter: Bool = true
    ) {
        self.emptyMenuBarClickToggles = emptyMenuBarClickToggles
        self.clockOpensNotificationCenter = clockOpensNotificationCenter
        self.autoHideDelay = autoHideDelay
        self.alwaysHiddenSectionEnabled = alwaysHiddenSectionEnabled
        self.toggleOpensFloatingBar = toggleOpensFloatingBar
        self.floatingBarIncludesAlwaysHidden = floatingBarIncludesAlwaysHidden
        self.captureItemImages = captureItemImages
        self.toggleHotKey = toggleHotKey
        self.floatingBarHotKey = floatingBarHotKey
    }

    private enum CodingKeys: String, CodingKey {
        case autoHideDelay, alwaysHiddenSectionEnabled, toggleOpensFloatingBar,
             floatingBarIncludesAlwaysHidden, captureItemImages, toggleHotKey, floatingBarHotKey,
             emptyMenuBarClickToggles, clockOpensNotificationCenter
    }

    public init(from decoder: Decoder) throws {
        let d = MenuTuckSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let delay = try c.decodeIfPresent(TimeInterval.self, forKey: .autoHideDelay) ?? d.autoHideDelay
        autoHideDelay = min(max(delay, Self.autoHideDelayRange.lowerBound), Self.autoHideDelayRange.upperBound)
        alwaysHiddenSectionEnabled =
            try c.decodeIfPresent(Bool.self, forKey: .alwaysHiddenSectionEnabled) ?? d.alwaysHiddenSectionEnabled
        toggleOpensFloatingBar =
            try c.decodeIfPresent(Bool.self, forKey: .toggleOpensFloatingBar) ?? d.toggleOpensFloatingBar
        floatingBarIncludesAlwaysHidden =
            try c.decodeIfPresent(Bool.self, forKey: .floatingBarIncludesAlwaysHidden)
                ?? d.floatingBarIncludesAlwaysHidden
        captureItemImages = try c.decodeIfPresent(Bool.self, forKey: .captureItemImages) ?? d.captureItemImages
        emptyMenuBarClickToggles =
            try c.decodeIfPresent(Bool.self, forKey: .emptyMenuBarClickToggles) ?? d.emptyMenuBarClickToggles
        clockOpensNotificationCenter =
            try c.decodeIfPresent(Bool.self, forKey: .clockOpensNotificationCenter) ?? d.clockOpensNotificationCenter
        // An explicitly cleared shortcut is stored as null and must stay cleared.
        toggleHotKey = c.contains(.toggleHotKey)
            ? try c.decodeIfPresent(KeyCombo.self, forKey: .toggleHotKey) : d.toggleHotKey
        floatingBarHotKey = c.contains(.floatingBarHotKey)
            ? try c.decodeIfPresent(KeyCombo.self, forKey: .floatingBarHotKey) : d.floatingBarHotKey
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(autoHideDelay, forKey: .autoHideDelay)
        try c.encode(alwaysHiddenSectionEnabled, forKey: .alwaysHiddenSectionEnabled)
        try c.encode(toggleOpensFloatingBar, forKey: .toggleOpensFloatingBar)
        try c.encode(floatingBarIncludesAlwaysHidden, forKey: .floatingBarIncludesAlwaysHidden)
        try c.encode(captureItemImages, forKey: .captureItemImages)
        try c.encode(emptyMenuBarClickToggles, forKey: .emptyMenuBarClickToggles)
        try c.encode(clockOpensNotificationCenter, forKey: .clockOpensNotificationCenter)
        try c.encode(toggleHotKey, forKey: .toggleHotKey)  // encodes null when cleared
        try c.encode(floatingBarHotKey, forKey: .floatingBarHotKey)
    }
}

/// Minimal key-value storage so settings can be tested without touching real defaults.
public protocol KeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: KeyValueStore {}

public final class SettingsStore {
    public static let key = "MenuTuck.settings.v1"
    private let store: KeyValueStore

    public init(store: KeyValueStore) { self.store = store }

    /// Stored settings, or defaults when nothing (or something unreadable) is stored.
    public func load() -> MenuTuckSettings {
        guard let data = store.data(forKey: Self.key),
              let settings = try? JSONDecoder().decode(MenuTuckSettings.self, from: data)
        else { return MenuTuckSettings() }
        return settings
    }

    public func save(_ settings: MenuTuckSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(settings) { store.set(data, forKey: Self.key) }
    }
}
