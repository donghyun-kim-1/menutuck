import AppKit
import ApplicationServices
import MenuTuckCore

/// `MenuTuck --click-methods-test`: for a few shown items, tries each way of opening an item's menu
/// and records whether a menu opened and whether the pointer moved. Closes each menu with Esc.
/// Output: ~/Library/Logs/MenuTuck/click-methods-<timestamp>.txt.
extension AppController {
    func runClickMethodsTestAndQuit() async {
        suspendAutoHideForTests = true
        start()
        await waitForStartup()
        setState(.expandedAll, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(captureImages: false, scope: .full)

        var lines: [String] = []
        func note(_ text: String) { lines.append(text); print(text) }
        note("MenuTuck click methods — \(ProcessInfo.processInfo.operatingSystemVersionString)")

        // A spread of owners: third-party and Apple items.
        var seen = Set<String>()
        let candidates = model.items.filter { $0.section == .visible && seen.insert($0.key.owner).inserted }.prefix(6)
        let agentPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier

        for item in candidates {
            var actions: CFArray?
            AXUIElementCopyActionNames(item.element, &actions)
            let children = AXRead.elements(item.element, kAXChildrenAttribute)
            note("· \(item.displayName.prefix(16)) actions=\((actions as? [String]) ?? []) children=\(children.count)")
            var row: [String] = []
            for method in ClickMethod.allCases {
                let before = CGEvent(source: nil)?.location ?? .zero
                let windowsBefore = WindowList.ownerWindowCount(pid: item.pid)
                let accepted = await method.perform(on: item, agentPID: agentPID)
                try? await Task.sleep(for: .milliseconds(450))
                let opened = WindowList.isMenuOpen() || WindowList.ownerWindowCount(pid: item.pid) > windowsBefore
                let after = CGEvent(source: nil)?.location ?? .zero
                let moved = hypot(after.x - before.x, after.y - before.y) > 2
                row.append("\(method.rawValue)=\(accepted ? "ok" : "err")/\(opened ? "열림" : "-")\(moved ? "/커서이동" : "")")
                if opened { await Self.dismissMenu() }
                if moved { CGWarpMouseCursorPosition(before) }
                try? await Task.sleep(for: .milliseconds(300))
            }
            note("\(item.displayName.prefix(16)) [\(item.key.owner)]: " + row.joined(separator: "  "))
        }
        setState(.expanded, restartAutoHide: false, source: "test-end")
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? (lines.joined(separator: "\n") + "\n")
            .write(to: library.appendingPathComponent("Logs/MenuTuck/click-methods-\(stamp).txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    static func dismissMenu() async {
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: source, virtualKey: 0x35, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: 0x35, keyDown: false)?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(250))
    }
}

enum ClickMethod: String, CaseIterable {
    case press = "AXPress"
    case pressChild = "AXPress(child)"
    case showMenu = "AXShowMenu"
    case postToAgent = "pid(MenuBarAgent)"

    /// Returns whether the request was accepted (not whether a menu opened).
    @MainActor
    func perform(on item: MenuBarItem, agentPID: pid_t?) async -> Bool {
        switch self {
        case .press:
            return AXUIElementPerformAction(item.element, kAXPressAction as CFString) == .success
        case .pressChild:
            guard let child = AXRead.elements(item.element, kAXChildrenAttribute).first else { return false }
            return AXUIElementPerformAction(child, kAXPressAction as CFString) == .success
        case .showMenu:
            return AXUIElementPerformAction(item.element, kAXShowMenuAction as CFString) == .success
        case .postToAgent:
            guard let agentPID else { return false }
            await EventActions.click(at: item.center, toPID: agentPID)
            return true
        }
    }
}
