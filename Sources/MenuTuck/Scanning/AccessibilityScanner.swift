import AppKit
import ApplicationServices
import MenuTuckCore

struct RunningAppSnapshot: Sendable {
    let pid: pid_t
    let name: String
    let bundleID: String?
    /// Regular apps have a main menu as their first menu bar; it is not a status item area.
    let isRegular: Bool
    /// Background-only apps (no UI at all) normally cannot show menu bar items.
    let isBackgroundOnly: Bool

    @MainActor
    static func current() -> [RunningAppSnapshot] {
        NSWorkspace.shared.runningApplications
            .filter { !$0.isTerminated }
            .map {
                RunningAppSnapshot(
                    pid: $0.processIdentifier,
                    name: $0.localizedName ?? $0.bundleIdentifier ?? "pid \($0.processIdentifier)",
                    bundleID: $0.bundleIdentifier,
                    isRegular: $0.activationPolicy == .regular,
                    isBackgroundOnly: $0.activationPolicy == .prohibited
                )
            }
    }
}

/// One status item as Accessibility reports it.
struct RawMenuBarItem {
    let element: AXUIElement
    let app: RunningAppSnapshot
    /// Global, top-left origin.
    let frame: CGRect
    let title: String?
    let axDescription: String?
    let help: String?
    let identifier: String?
}

/// Thin typed wrappers around the Accessibility C API.
enum AXRead {
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        (value(element, attribute) as? [AXUIElement]) ?? []
    }

    /// Several attributes in a single round trip to the app. Missing attributes are left out.
    static func batch(_ element: AXUIElement, _ attributes: [String]) -> [String: CFTypeRef] {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &values) == .success,
              let array = values as? [CFTypeRef], array.count == attributes.count
        else { return [:] }
        var result: [String: CFTypeRef] = [:]
        for (name, value) in zip(attributes, array) {
            // Per-attribute errors come back as AXValues of type .axError.
            if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError { continue }
            result[name] = value
        }
        return result
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        let values = batch(element, [kAXPositionAttribute, kAXSizeAttribute])
        return frame(position: values[kAXPositionAttribute], size: values[kAXSizeAttribute])
    }

    static func frame(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        guard let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent)
        else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}

/// Finds every status item of the given apps through Accessibility.
///
/// - Apps are asked in parallel: each one is a separate IPC peer, and one slow app no longer holds
///   up all the others.
/// - Each candidate element is read with one batched request instead of one request per attribute.
/// - Every app costs at most a few `messagingTimeout`s if it does not answer; the time each app took
///   is reported so callers can rest slow apps (see `SlowOwnerCooldown`).
/// - Nothing here touches the main thread, which must stay free to answer Accessibility queries
///   about MenuTuck's own items.
final class AccessibilityScanner: Sendable {
    struct Result {
        var items: [RawMenuBarItem]
        /// Seconds each scanned app took.
        var durations: [pid_t: TimeInterval]
    }

    static let messagingTimeout: Float = 0.25
    private static let maxDepth = 3
    private static let itemAttributes = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute,
        kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXIdentifierAttribute,
    ]

    func scan(apps: [RunningAppSnapshot]) async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.scanSync(apps: apps))
            }
        }
    }

    static func scanSync(apps: [RunningAppSnapshot]) -> Result {
        guard AXIsProcessTrusted(), !apps.isEmpty else { return Result(items: [], durations: [:]) }
        let lock = NSLock()
        var perApp = [[RawMenuBarItem]](repeating: [], count: apps.count)
        var durations: [pid_t: TimeInterval] = [:]
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            let app = apps[index]
            let start = Date()
            let items = scanApp(app)
            let elapsed = Date().timeIntervalSince(start)
            lock.lock()
            perApp[index] = items
            durations[app.pid] = elapsed
            lock.unlock()
        }
        return Result(items: deduplicated(perApp.flatMap { $0 }), durations: durations)
    }

    private static func scanApp(_ app: RunningAppSnapshot) -> [RawMenuBarItem] {
        let appElement = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
        var items: [RawMenuBarItem] = []
        for (bar, extrasOnly) in statusMenuBars(of: appElement, app: app) {
            for child in AXRead.elements(bar, kAXChildrenAttribute) {
                collect(child, depth: 0, app: app, extrasOnly: extrasOnly, into: &items)
            }
        }
        return items
    }

    /// Menu bars that may hold status items. `extrasOnly` marks a bar that Accessibility also
    /// reports as the app's main menu: from it only elements explicitly marked as menu extras are
    /// taken, so an app's Apple/File/Edit menus are never mistaken for status items. MenuTuck's own
    /// items are always taken (they are identified by their accessibility identifiers).
    private static func statusMenuBars(of appElement: AXUIElement, app: RunningAppSnapshot) -> [(AXUIElement, Bool)] {
        let top = AXRead.batch(appElement, [kAXExtrasMenuBarAttribute, kAXMenuBarAttribute, kAXChildrenAttribute])
        if let extras = top[kAXExtrasMenuBarAttribute], CFGetTypeID(extras) == AXUIElementGetTypeID() {
            return [(extras as! AXUIElement, false)]
        }
        let mainMenu = top[kAXMenuBarAttribute].flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
        var bars = ((top[kAXChildrenAttribute] as? [AXUIElement]) ?? [])
            .filter { AXRead.string($0, kAXRoleAttribute) == kAXMenuBarRole }
        if mainMenu == nil, app.isRegular { bars = Array(bars.dropFirst()) }
        let isSelf = app.pid == ProcessInfo.processInfo.processIdentifier
        return bars.map { bar in
            let isMainMenu = mainMenu.map { CFEqual(bar, $0) } ?? false
            return (bar, isMainMenu && !isSelf)
        }
    }

    private static func collect(_ element: AXUIElement, depth: Int, app: RunningAppSnapshot, extrasOnly: Bool,
                                into items: inout [RawMenuBarItem]) {
        let values = AXRead.batch(element, itemAttributes)
        let role = values[kAXRoleAttribute] as? String
        let subrole = values[kAXSubroleAttribute] as? String
        if extrasOnly, subrole != "AXMenuExtra" { return }
        if role == kAXMenuBarItemRole || subrole == "AXMenuExtra" {
            if let frame = AXRead.frame(position: values[kAXPositionAttribute], size: values[kAXSizeAttribute]),
               isPlausible(frame)
            {
                items.append(RawMenuBarItem(
                    element: element, app: app, frame: frame,
                    title: values[kAXTitleAttribute] as? String,
                    axDescription: values[kAXDescriptionAttribute] as? String,
                    help: values[kAXHelpAttribute] as? String,
                    identifier: values[kAXIdentifierAttribute] as? String
                ))
            }
            return
        }
        // Wrapper groups: look a few levels down for the real item.
        guard depth < maxDepth else { return }
        for child in AXRead.elements(element, kAXChildrenAttribute) {
            collect(child, depth: depth + 1, app: app, extrasOnly: extrasOnly, into: &items)
        }
    }

    /// Menu bar items are short. Widths up to 12,000 pt are allowed because a hiding divider is wide.
    private static func isPlausible(_ frame: CGRect) -> Bool {
        frame.width > 0 && frame.height > 0 && frame.height <= 80 && frame.width <= 12_000
    }

    /// The same element can be reachable through two paths (e.g. a wrapper and its child).
    private static func deduplicated(_ items: [RawMenuBarItem]) -> [RawMenuBarItem] {
        var seen = Set<String>()
        return items.filter { item in
            let key = "\(item.app.pid)|\(item.frame.minX)|\(item.frame.minY)|\(item.frame.width)|\(item.frame.height)"
            return seen.insert(key).inserted
        }
    }
}
