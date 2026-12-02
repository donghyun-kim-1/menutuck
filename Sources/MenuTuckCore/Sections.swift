import CoreGraphics

/// The three areas MenuTuck divides the menu bar into, from right to left:
///
///     [ always hidden ] ‖ [ hidden ] | [ visible ] ‹toggle› [ visible ]
///                       ↑            ↑
///          always-hidden divider    hidden divider
public enum MenuBarSection: String, Codable, CaseIterable, Sendable {
    case visible
    case hidden
    case alwaysHidden

    public var displayName: String {
        switch self {
        case .visible: "표시"
        case .hidden: "숨김"
        case .alwaysHidden: "항상 숨김"
        }
    }
}

/// What the user currently sees.
public enum BarState: String, Codable, Sendable {
    /// Hidden and always-hidden items are pushed off screen.
    case collapsed
    /// Hidden items are shown; always-hidden items stay off screen.
    case expanded
    /// Everything is shown, including the always-hidden section.
    case expandedAll

    public var revealedSections: Set<MenuBarSection> {
        switch self {
        case .collapsed: [.visible]
        case .expanded: [.visible, .hidden]
        case .expandedAll: [.visible, .hidden, .alwaysHidden]
        }
    }

    /// The state a plain click on the toggle moves to.
    public var toggled: BarState {
        self == .collapsed ? .expanded : .collapsed
    }

    /// The smallest state that shows `section`.
    public static func revealing(_ section: MenuBarSection) -> BarState {
        switch section {
        case .visible: .collapsed
        case .hidden: .expanded
        case .alwaysHidden: .expandedAll
        }
    }

    /// Widths of the two divider status items for this state.
    /// `alwaysHidden` is nil when that section is switched off and its divider should not exist.
    public func dividerLengths(alwaysHiddenEnabled: Bool, metrics: DividerMetrics = .init())
        -> (hidden: CGFloat, alwaysHidden: CGFloat?)
    {
        let hidden: CGFloat = self == .collapsed ? metrics.hidingLength : metrics.visibleLength
        guard alwaysHiddenEnabled else { return (hidden, nil) }
        let always: CGFloat = self == .expandedAll ? metrics.visibleLength : metrics.hidingLength
        return (hidden, always)
    }
}

/// Divider widths. A divider hides everything to its left by becoming very wide.
/// AppKit caps the effective width (about 5,000 pt was observed on macOS 27.2), which
/// is still wider than any single display's menu bar.
public struct DividerMetrics: Equatable, Sendable {
    public var visibleLength: CGFloat
    public var hidingLength: CGFloat

    public init(visibleLength: CGFloat = 14, hidingLength: CGFloat = 10_000) {
        self.visibleLength = visibleLength
        self.hidingLength = hidingLength
    }
}

/// Screen frames (global, top-left origin, as Accessibility reports them) of MenuTuck's own items.
public struct ControlItemFrames: Equatable, Sendable {
    public var toggle: CGRect?
    public var hiddenDivider: CGRect?
    public var alwaysHiddenDivider: CGRect?

    public init(toggle: CGRect? = nil, hiddenDivider: CGRect? = nil, alwaysHiddenDivider: CGRect? = nil) {
        self.toggle = toggle
        self.hiddenDivider = hiddenDivider
        self.alwaysHiddenDivider = alwaysHiddenDivider
    }

    public var isEmpty: Bool { toggle == nil && hiddenDivider == nil && alwaysHiddenDivider == nil }
}

public enum LayoutIssue: String, Codable, Equatable, Sendable {
    /// The hidden divider sits right of the toggle, so collapsing would hide the toggle itself.
    case hiddenDividerRightOfToggle
    /// The always-hidden divider sits right of the hidden divider.
    case alwaysHiddenDividerRightOfHiddenDivider
    /// MenuTuck could not locate its own items (usually no Accessibility permission yet).
    case controlItemsNotLocated

    public var message: String {
        switch self {
        case .hiddenDividerRightOfToggle:
            "숨김 구분자(|)가 토글 버튼 오른쪽에 있습니다. ⌘를 누른 채 구분자를 토글 버튼 왼쪽으로 끌어 주세요. 이 상태에서는 숨기기를 하지 않습니다."
        case .alwaysHiddenDividerRightOfHiddenDivider:
            "항상 숨김 구분자(‖)가 숨김 구분자(|)보다 오른쪽에 있습니다. ⌘를 누른 채 왼쪽으로 옮겨 주세요."
        case .controlItemsNotLocated:
            "MenuTuck 항목의 위치를 찾지 못했습니다. 손쉬운 사용 권한을 확인해 주세요."
        }
    }

    /// Issues that make collapsing unsafe (the toggle could disappear with nothing to bring it back).
    public var blocksCollapse: Bool { self == .hiddenDividerRightOfToggle }
}

public struct ControlItemLayout: Equatable, Sendable {
    public var frames: ControlItemFrames

    public init(frames: ControlItemFrames) { self.frames = frames }

    // All comparisons use left edges (minX). A hiding divider is reported differently by OS
    // version: classically it grows leftwards (right edge fixed), while on macOS 27.2
    // Accessibility reports it growing rightwards (left edge fixed) and leaves neighbouring items'
    // frames unchanged. The left edge orders items correctly in both cases.

    public func validate(alwaysHiddenEnabled: Bool) -> [LayoutIssue] {
        guard !frames.isEmpty else { return [.controlItemsNotLocated] }
        var issues: [LayoutIssue] = []
        if let toggle = frames.toggle, let hidden = frames.hiddenDivider, hidden.minX >= toggle.minX {
            issues.append(.hiddenDividerRightOfToggle)
        }
        if alwaysHiddenEnabled, let hidden = frames.hiddenDivider, let always = frames.alwaysHiddenDivider,
           always.minX >= hidden.minX
        {
            issues.append(.alwaysHiddenDividerRightOfHiddenDivider)
        }
        return issues
    }

    /// Which section an item belongs to: an item whose centre lies left of a divider's left
    /// edge is on that divider's hidden side.
    public func section(ofItemFrame frame: CGRect) -> MenuBarSection {
        let x = frame.midX
        if let always = frames.alwaysHiddenDivider, x < always.minX { return .alwaysHidden }
        if let hidden = frames.hiddenDivider, x < hidden.minX { return .hidden }
        return .visible
    }
}

/// Decides which of MenuTuck's own Accessibility elements is which.
public enum ControlItemRole: String, CaseIterable, Codable, Sendable {
    case toggle
    case hiddenDivider
    case alwaysHiddenDivider

    /// Used as both the NSStatusItem autosave name and the button's accessibility identifier.
    public var identifier: String { "MenuTuck.\(rawValue)" }

    public init?(identifier: String?) {
        guard let identifier, let role = Self.allCases.first(where: { $0.identifier == identifier }) else {
            return nil
        }
        self = role
    }

    /// Assigns frames to roles. Identifiers win; anything unidentified is assigned by position,
    /// right to left (toggle, hidden divider, always-hidden divider), which is the order MenuTuck
    /// creates them in.
    public static func classify(_ ownItems: [(identifier: String?, frame: CGRect)]) -> ControlItemFrames {
        var result = ControlItemFrames()
        var unassigned: [CGRect] = []
        for item in ownItems {
            switch ControlItemRole(identifier: item.identifier) {
            case .toggle?: result.toggle = item.frame
            case .hiddenDivider?: result.hiddenDivider = item.frame
            case .alwaysHiddenDivider?: result.alwaysHiddenDivider = item.frame
            case nil: unassigned.append(item.frame)
            }
        }
        // Order by left edge: a wide divider may extend in either direction (see validate()).
        for frame in unassigned.sorted(by: { $0.minX > $1.minX }) {
            if result.toggle == nil { result.toggle = frame }
            else if result.hiddenDivider == nil { result.hiddenDivider = frame }
            else if result.alwaysHiddenDivider == nil { result.alwaysHiddenDivider = frame }
        }
        return result
    }
}
