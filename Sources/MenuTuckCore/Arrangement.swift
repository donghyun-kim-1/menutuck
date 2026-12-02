import Foundation

/// Rules for moving items between sections from the settings window or the floating bar.
public enum MoveCheck {
    public enum Refusal: Equatable, Sendable {
        case sameSection(MenuBarSection)
        /// "Always hidden" is turned off in the settings.
        case sectionDisabled(MenuBarSection)
        case noAccessibility
        /// A move of this item is already queued or running.
        case alreadyMoving

        public var message: String {
            switch self {
            case .sameSection(let section): "이미 \(section.displayName) 영역에 있습니다."
            case .sectionDisabled(let section): "‘\(section.displayName)’ 영역이 꺼져 있습니다. 일반 탭에서 켤 수 있습니다."
            case .noAccessibility: "항목을 옮기려면 손쉬운 사용 권한이 필요합니다."
            case .alreadyMoving: "이 항목은 이미 이동 중이거나 대기 중입니다."
            }
        }
    }

    /// Why a move must not start, or nil when it may.
    public static func refusal(current: MenuBarSection, target: MenuBarSection, alwaysHiddenEnabled: Bool,
                               hasAccessibility: Bool, alreadyMoving: Bool) -> Refusal? {
        if !hasAccessibility { return .noAccessibility }
        if alreadyMoving { return .alreadyMoving }
        if target == .alwaysHidden && !alwaysHiddenEnabled { return .sectionDisabled(target) }
        if current == target { return .sameSection(target) }
        return nil
    }
}

/// What to tell the user once a move has been measured.
public struct MoveOutcome: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case success, failure, info }

    public var kind: Kind
    public var message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }

    /// - Parameters:
    ///   - landed: the item's section in the rescan after the drag; nil when it was not found.
    ///   - splitApp: the app's name when its items now sit on both sides and macOS 27 will keep
    ///     the app shown (see `SplitApps`).
    public static func after(name: String, target: MenuBarSection, landed: MenuBarSection?, splitApp: String? = nil) -> MoveOutcome {
        guard let landed else {
            return MoveOutcome(kind: .failure,
                               message: "‘\(name)’을(를) 옮긴 뒤 다시 찾지 못했습니다. 메뉴 막대에서 위치를 확인해 주세요.")
        }
        guard landed == target else {
            return MoveOutcome(kind: .failure,
                               message: "‘\(name)’을(를) \(target.displayName) 영역으로 옮기지 못했습니다. 지금은 \(landed.displayName) 영역에 있습니다. ⌘를 누른 채 메뉴 막대에서 직접 끌어 주세요.")
        }
        var message = "‘\(name)’ → \(target.displayName) 영역으로 옮겼습니다."
        if let splitApp {
            message += " 단, ‘\(splitApp)’의 다른 항목이 다른 영역에 있어 macOS 27에서는 앱 단위로 표시가 우선합니다."
        }
        return MoveOutcome(kind: .success, message: message)
    }
}

/// Apps whose items sit in different sections. With assessment mode (macOS 27) the system hides
/// whole apps, so such an app cannot be hidden item by item: the shown side wins.
public enum SplitApps {
    public struct Item: Equatable, Sendable {
        public var ownerBundleID: String?
        public var identifier: String?
        public var appName: String
        public var section: MenuBarSection

        public init(ownerBundleID: String?, identifier: String?, appName: String, section: MenuBarSection) {
            self.ownerBundleID = ownerBundleID
            self.identifier = identifier
            self.appName = appName
            self.section = section
        }
    }

    public struct Split: Equatable, Sendable {
        public var bundleID: String
        public var appName: String
        public var sections: Set<MenuBarSection>

        /// Shown items and hidden items: the app stays shown even when collapsed.
        public var alwaysShown: Bool { sections.contains(.visible) }

        public var message: String {
            alwaysShown
                ? "‘\(appName)’: 항목이 표시 영역과 숨김 영역에 나뉘어 있어 모두 표시됩니다(macOS 27은 앱 단위로만 숨김)."
                : "‘\(appName)’: 숨김을 펼치면 ‘항상 숨김’ 항목도 함께 보입니다(macOS 27은 앱 단위로만 숨김)."
        }
    }

    /// Splits by app, in the order the apps first appear. Apple items the system hides one by one,
    /// and items without an owning app, are hidden individually and never split.
    public static func find(_ items: [Item]) -> [Split] {
        var order: [String] = []
        var sections: [String: Set<MenuBarSection>] = [:]
        var names: [String: String] = [:]
        for item in items {
            guard let bundle = item.ownerBundleID, !bundle.isEmpty, bundle != SystemMenuExtra.agentBundleID,
                  SystemMenuExtra.rawValue(forIdentifier: item.identifier) == nil,
                  item.identifier?.lowercased().hasPrefix("com.apple.menuextra.") != true
            else { continue }
            if sections[bundle] == nil { order.append(bundle) }
            sections[bundle, default: []].insert(item.section)
            names[bundle] = names[bundle] ?? item.appName
        }
        return order.compactMap { bundle in
            guard let set = sections[bundle], set.count > 1 else { return nil }
            return Split(bundleID: bundle, appName: names[bundle] ?? bundle, sections: set)
        }
    }
}

/// Serial order for move requests: one at a time, each item at most once in line.
public struct MoveQueue<Item: Equatable>: Sendable where Item: Sendable {
    public private(set) var waiting: [(item: Item, target: MenuBarSection)] = []
    public private(set) var current: Item?

    public init() {}

    public func contains(_ item: Item) -> Bool {
        current == item || waiting.contains { $0.item == item }
    }

    /// Adds a request. Returns false when the item is already queued or moving.
    public mutating func enqueue(_ item: Item, to target: MenuBarSection) -> Bool {
        guard !contains(item) else { return false }
        waiting.append((item, target))
        return true
    }

    /// Takes the next request when nothing is running.
    public mutating func next() -> (item: Item, target: MenuBarSection)? {
        guard current == nil, !waiting.isEmpty else { return nil }
        let request = waiting.removeFirst()
        current = request.item
        return request
    }

    public mutating func finish() { current = nil }
}
