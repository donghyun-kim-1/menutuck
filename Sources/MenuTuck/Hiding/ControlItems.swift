import AppKit
import MenuTuckCore

/// MenuTuck's own three status items. Created right-to-left in this order on first launch,
/// then restored from their autosave names:
///
///     ‖ (always-hidden divider)   | (hidden divider)   ‹ (toggle)
@MainActor
final class ControlItems: NSObject {
    let toggle: NSStatusItem
    let hiddenDivider: NSStatusItem
    let alwaysHiddenDivider: NSStatusItem

    /// Plain click on the toggle or a divider. The flag is true for ⌥-click ("show all").
    var onPrimaryClick: ((_ showAll: Bool) -> Void)?
    /// Menu for right-click or ⌃-click.
    var menuBuilder: (() -> NSMenu)?

    private let metrics = DividerMetrics()
    private let hiddenGlyph = ControlItems.dividerImage(lines: 1)
    private let alwaysHiddenGlyph = ControlItems.dividerImage(lines: 2)

    override init() {
        toggle = Self.makeItem(.toggle, length: NSStatusItem.squareLength)
        hiddenDivider = Self.makeItem(.hiddenDivider, length: metrics.visibleLength)
        alwaysHiddenDivider = Self.makeItem(.alwaysHiddenDivider, length: metrics.visibleLength)
        super.init()

        // AppKit remembers an autosaved item's visibility. Never let an earlier "hidden" state
        // (e.g. from a test run) leave the toggle or the main divider invisible.
        toggle.isVisible = true
        hiddenDivider.isVisible = true

        for item in [toggle, hiddenDivider, alwaysHiddenDivider] {
            item.button?.target = self
            item.button?.action = #selector(buttonClicked(_:))
            // Act on press, like every other menu bar item (saves the click's duration).
            item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        toggle.button?.setAccessibilityLabel("MenuTuck: 숨긴 항목 보기/숨기기")
        hiddenDivider.button?.setAccessibilityLabel("MenuTuck 숨김 구분자")
        alwaysHiddenDivider.button?.setAccessibilityLabel("MenuTuck 항상 숨김 구분자")
        toggle.button?.toolTip = "클릭: 숨긴 항목 보기/숨기기 · ⌥클릭: 모두 보기 · 우클릭: 메뉴"
    }

    private static func makeItem(_ role: ControlItemRole, length: CGFloat) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: length)
        item.autosaveName = role.identifier
        item.button?.setAccessibilityIdentifier(role.identifier)
        return item
    }

    func apply(_ state: BarState, alwaysHiddenEnabled: Bool) {
        let lengths = state.dividerLengths(alwaysHiddenEnabled: alwaysHiddenEnabled, metrics: metrics)
        configureDivider(hiddenDivider, length: lengths.hidden, glyph: hiddenGlyph)
        alwaysHiddenDivider.isVisible = alwaysHiddenEnabled
        if let always = lengths.alwaysHidden {
            configureDivider(alwaysHiddenDivider, length: always, glyph: alwaysHiddenGlyph)
        }
        updateToggleImage(for: state)
    }

    /// Used when the system does the hiding (macOS 27 assessment mode). Dividers keep their
    /// normal width and only mark section boundaries; while collapsed they have no image, which
    /// MenuBarAgent draws at zero width, so they do not leave gaps.
    func applyMarkers(_ state: BarState, alwaysHiddenEnabled: Bool) {
        let showGlyphs = state != .collapsed
        for (item, glyph) in [(hiddenDivider, hiddenGlyph), (alwaysHiddenDivider, alwaysHiddenGlyph)] {
            item.length = metrics.visibleLength
            item.button?.title = ""
            item.button?.image = showGlyphs ? glyph : nil
            item.button?.toolTip = showGlyphs ? "⌘를 누른 채 다른 항목을 이 구분자 왼쪽으로 끌면 숨겨집니다." : nil
        }
        alwaysHiddenDivider.isVisible = alwaysHiddenEnabled
        updateToggleImage(for: state)
    }

    private func updateToggleImage(for state: BarState) {
        let symbol = state == .collapsed ? "chevron.left" : "chevron.right"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "MenuTuck")
        image?.isTemplate = true
        toggle.button?.image = image
    }

    private func configureDivider(_ item: NSStatusItem, length: CGFloat, glyph: NSImage) {
        let hiding = length > metrics.visibleLength
        item.length = length
        item.button?.image = hiding ? nil : glyph
        item.button?.title = ""
        item.button?.toolTip = hiding ? nil : "⌘를 누른 채 다른 항목을 이 구분자 왼쪽으로 끌면 숨겨집니다."
    }

    /// Where the toggle is on screen (AppKit coordinates), when AppKit reports it.
    /// On macOS 27 the menu bar is drawn by MenuBarAgent and the local window frame is
    /// always at x = 0, so callers must have a fallback.
    func toggleAnchor() -> NSPoint? {
        guard let frame = toggle.button?.window?.frame, frame.minX > 0 else { return nil }
        return NSPoint(x: frame.midX, y: frame.minY)
    }

    func showMenu(_ menu: NSMenu) {
        toggle.menu = menu
        toggle.button?.performClick(nil)
        toggle.menu = nil
    }

    @objc private func buttonClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        // ⌘-press is the start of rearranging the item itself, not a click.
        if event?.modifierFlags.contains(.command) == true { return }
        let isSecondary = event?.type == .rightMouseDown || event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
        if isSecondary, let menu = menuBuilder?() {
            showMenu(menu)
            if let event { endPressTracking(of: sender, pressedWith: event) }
        } else {
            onPrimaryClick?(event?.modifierFlags.contains(.option) == true)
        }
    }

    /// The action runs on press, inside the button's own tracking of that press, and the menu opened
    /// from it takes the release. The button would then keep waiting for a release that never comes,
    /// leaving the main run loop in event-tracking mode, where default-mode timers (auto-hide) never
    /// fire. Hands that tracking the release it is waiting for.
    private func endPressTracking(of button: NSStatusBarButton, pressedWith press: NSEvent) {
        let releaseType: NSEvent.EventType
        switch press.type {
        case .leftMouseDown: releaseType = .leftMouseUp
        case .rightMouseDown: releaseType = .rightMouseUp
        default: return
        }
        guard let release = NSEvent.mouseEvent(
            with: releaseType, location: press.locationInWindow, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: button.window?.windowNumber ?? press.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 0
        ) else { return }
        NSApp.postEvent(release, atStart: true)
    }

    /// A slim vertical bar (or two) drawn as a template image.
    static func dividerImage(lines: Int) -> NSImage {
        let width: CGFloat = lines == 1 ? 6 : 9
        let image = NSImage(size: NSSize(width: width, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            for index in 0..<lines {
                let x = (lines == 1 ? 2.25 : 2 + CGFloat(index) * 3.5)
                NSBezierPath(roundedRect: NSRect(x: x, y: 2, width: 1.5, height: 12), xRadius: 0.75, yRadius: 0.75)
                    .fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Forgets saved positions so the next launch places the items in their default order.
    static func forgetSavedPositions() {
        let defaults = UserDefaults.standard
        for role in ControlItemRole.allCases {
            defaults.removeObject(forKey: "NSStatusItem Preferred Position \(role.identifier)")
            defaults.removeObject(forKey: "NSStatusItem Visible \(role.identifier)")
        }
    }
}
