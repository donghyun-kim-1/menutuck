import AppKit
import ApplicationServices
import MenuTuckCore
import ScreenCaptureKit

/// `MenuTuck --layout-editor-test`: drives the settings window's arrangement editor on the real
/// menu bar, then puts everything back.
///
/// Checks refusals that must not touch the menu bar (same section, a section turned off, an item
/// that is already moving), an item that disappeared, a failed drag (simulated), a real drag and
/// drop from the hidden column to the shown column, and moving it back through the row's ⋯ menu
/// operated through Accessibility (the path VoiceOver and the keyboard use). Each real move is
/// checked against a fresh full scan and the hiding plan. The pointer moves during the drag.
/// Output: ~/Library/Logs/MenuTuck/layout-editor-<timestamp>.txt and layout-editor-*.png.
extension AppController {
    func runLayoutEditorTestAndQuit() async {
        suspendAutoHideForTests = true
        start()
        await waitForStartup()
        setState(.expandedAll, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(scope: .full)
        let original = Dictionary(model.items.map { ($0.id, $0.section) }, uniquingKeysWith: { first, _ in first })
        setState(.collapsed, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(700))

        var lines: [String] = []
        var failures = 0
        var unverified: [String] = []
        func note(_ text: String) { lines.append(text); print(text) }
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            note("\(ok ? "PASS" : "FAIL")  \(text)")
        }
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Logs/MenuTuck", isDirectory: true)

        // An app with exactly one item, in Hidden, with a unique name: moving it cannot split an app.
        let counts = Dictionary(grouping: model.items, by: { $0.key.owner }).mapValues(\.count)
        let names = Dictionary(grouping: model.items, by: \.displayName).mapValues(\.count)
        guard let target = model.items.first(where: {
            $0.section == .hidden && $0.key.ownerBundleID != nil && counts[$0.key.owner] == 1
                && names[$0.displayName] == 1 && !$0.displayName.isEmpty
        }) else {
            note("중단: 단독 앱의 숨김 항목이 없습니다.")
            return finishLayoutEditorTest(lines + ["결과: 실패 1건"])
        }
        note("대상: \(target.displayName) (\(target.key.owner))")
        let splitsNow = splitApps()
        note("현재 영역이 나뉜 앱: \(splitsNow.isEmpty ? "없음" : splitsNow.map { "\($0.appName)\($0.sections.map(\.displayName).sorted())" }.joined(separator: ", "))")

        openSettings(tab: .items)
        try? await Task.sleep(for: .milliseconds(1500))
        await captureSettingsWindow(to: logs.appendingPathComponent("layout-editor-before.png"))
        if CommandLine.arguments.contains("--drag-only") {
            // Dry run of the drop alone: the move after it skips the menu bar drag.
            skipDragForTests = true
            let dump = await Self.ownAXNodes()
            let shown = dump.first { $0.role == "AXGroup" && $0.text.hasPrefix("\(MenuBarSection.visible.displayName) 영역") }
            let row = dump.first { $0.role == "AXStaticText" && $0.text == target.displayName }
            note("행 \(row.map { "\($0.frame)" } ?? "없음") · 표시 열 \(shown.map { "\($0.frame)" } ?? "없음")")
            note("메뉴 버튼: \(dump.filter { $0.role == "AXMenuButton" }.prefix(3).map(\.text))")
            await bringSettingsWindowForward(note: note)
            if let shown, let row {
                await Self.dragInWindow(from: CGPoint(x: row.frame.midX, y: row.frame.midY),
                                        to: CGPoint(x: shown.frame.midX, y: shown.frame.maxY - 40))
                await waitForMovesIfAny()
            }
            moveLog.forEach { note("  \($0)") }
            return finishLayoutEditorTest(lines)
        }
        if CommandLine.arguments.contains("--menu-only") {
            skipDragForTests = true
            let dump = await Self.ownAXNodes()
            if let button = dump.first(where: { $0.role == "AXMenuButton" && $0.text == "\(target.displayName) 작업" }) {
                let problem = await Self.chooseMenuItem(of: button.element, titled: "\(MenuBarSection.visible.displayName) 영역으로 이동")
                note("메뉴 조작: \(problem ?? "선택함")")
                await waitForMovesIfAny()
            } else {
                note("메뉴 버튼 없음")
            }
            moveLog.forEach { note("  \($0)") }
            return finishLayoutEditorTest(lines)
        }
        if CommandLine.arguments.contains("--ax-dump") {
            let dump = await Self.ownAXNodes()
            note("AX 노드 \(dump.count)개")
            dump.filter { !$0.text.isEmpty || $0.role.contains("Button") || $0.role == "AXGroup" }.prefix(200)
                .forEach { note("  \($0.role) ‘\($0.text)’ \(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))×\(Int($0.frame.height))") }
            return finishLayoutEditorTest(lines)
        }

        func waitForMoves(_ timeout: TimeInterval = 20) async {
            let deadline = Date().addingTimeInterval(timeout)
            try? await Task.sleep(for: .milliseconds(200))
            while (isProcessingMoves || !model.moveStates.isEmpty), Date() < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        func moveTransitions(since count: Int) -> Int { transitions.dropFirst(count).filter { $0.source == "move" }.count }

        // 1. Same section: refused at once, menu bar untouched.
        var before = transitions.count
        requestMove(target, to: .hidden)
        check(model.moveFeedback?.outcome.kind == .info && model.moveFeedback?.outcome.message.contains("이미") == true
              && moveTransitions(since: before) == 0,
              "같은 영역: 메뉴 막대를 건드리지 않고 안내 (‘\(model.moveFeedback?.outcome.message ?? "")’)")

        // 2. A section that is turned off (only in memory; nothing is saved or re-hidden).
        let savedSettings = model.settings
        model.settings.alwaysHiddenSectionEnabled = false
        before = transitions.count
        requestMove(target, to: .alwaysHidden)
        check(model.moveFeedback?.outcome.kind == .failure && model.moveFeedback?.outcome.message.contains("꺼져") == true
              && moveTransitions(since: before) == 0,
              "꺼진 영역: 거절하고 안내 (‘\(model.moveFeedback?.outcome.message ?? "")’)")
        model.settings = savedSettings

        // 3. An item that no longer exists, requested twice in a row: one runs, the repeat is refused.
        let ghost = MenuBarItem(id: "layout-editor-test-ghost", key: target.key, element: target.element, pid: target.pid,
                                frame: target.frame, displayName: "사라진 항목", section: .hidden)
        requestMove(ghost, to: .visible)
        requestMove(ghost, to: .visible)
        check(moveLog.last?.contains("refused layout-editor-test-ghost") == true, "연속 요청: 같은 항목의 두 번째 요청은 대기열에서 거절")
        await waitForMoves()
        check(model.moveFeedback?.outcome.kind == .failure && model.moveFeedback?.outcome.message.contains("찾지 못했습니다") == true,
              "사라진 대상: 실패로 안내 (‘\(model.moveFeedback?.outcome.message ?? "")’)")

        // 4. A drag that does not take (simulated): failure with where the item really is.
        skipDragForTests = true
        requestMove(target, to: .visible)
        await waitForMoves()
        skipDragForTests = false
        check(model.moveFeedback?.outcome.kind == .failure && model.moveFeedback?.outcome.message.contains("지금은 숨김 영역") == true,
              "이동 실패: 실제 위치(숨김)와 함께 실패 안내 (‘\(model.moveFeedback?.outcome.message ?? "")’)")

        // 5. Real drag and drop in the settings window: Hidden column → Shown column.
        let nodes = await Self.ownAXNodes()
        let shownColumn = nodes.first { $0.role == "AXGroup" && $0.text.hasPrefix("\(MenuBarSection.visible.displayName) 영역") }
        let hiddenColumn = nodes.first { $0.role == "AXGroup" && $0.text.hasPrefix("\(MenuBarSection.hidden.displayName) 영역") }
        let row = nodes.first { node in
            node.role == "AXStaticText" && node.text == target.displayName
                && (hiddenColumn.map { $0.frame.contains(CGPoint(x: node.frame.midX, y: node.frame.midY)) } ?? true)
        }
        check(nodes.contains { $0.role == "AXMenuButton" && $0.text == "\(target.displayName) 작업" },
              "행마다 VoiceOver·키보드로 도달하는 ⋯ 메뉴 버튼(‘\(target.displayName) 작업’)")
        var droppedOK = false
        await bringSettingsWindowForward(note: note)
        if let shownColumn, let row {
            let queuedBefore = moveLog.count
            await Self.dragInWindow(from: CGPoint(x: row.frame.midX, y: row.frame.midY),
                                    to: CGPoint(x: shownColumn.frame.midX, y: shownColumn.frame.maxY - 40))
            try? await Task.sleep(for: .milliseconds(400))
            droppedOK = moveLog.dropFirst(queuedBefore).contains { $0.contains("queued \(target.id) → visible (drop)") }
            check(droppedOK, "설정 창에서 숨김 → 표시 열로 끌어 놓기가 이동 요청이 됨")
        } else {
            check(false, "설정 창에서 행·열을 찾음 (행 \(row != nil), 표시 열 \(shownColumn != nil))")
        }
        if !droppedOK {
            unverified.append("끌어 놓기(대체로 메뉴 경로 요청으로 이동 검증)")
            requestMove(target, to: .visible, source: "test-fallback")
        }
        await waitForMoves()
        check(model.moveFeedback?.outcome.kind == .success, "이동 성공 안내 (‘\(model.moveFeedback?.outcome.message ?? "")’)")
        await verifyPlacement(of: target, expected: .visible, label: "표시", check: check)
        await captureSettingsWindow(to: logs.appendingPathComponent("layout-editor-after-move.png"))

        // 6. Back to Hidden through the row's ⋯ menu, operated through Accessibility.
        let movedNodes = await Self.ownAXNodes()
        var menuOK = false
        if let button = movedNodes.first(where: { $0.role == "AXMenuButton" && $0.text == "\(target.displayName) 작업" }) {
            let queuedBefore = moveLog.count
            let problem = await Self.chooseMenuItem(of: button.element, titled: "\(MenuBarSection.hidden.displayName) 영역으로 이동")
            if let problem { note("메뉴 조작: \(problem)") }
            menuOK = problem == nil
            try? await Task.sleep(for: .milliseconds(400))
            menuOK = menuOK && moveLog.dropFirst(queuedBefore).contains { $0.contains("queued \(target.id) → hidden (menu)") }
        }
        check(menuOK, "⋯ 메뉴(손쉬운 사용 경로)로 ‘숨김 영역으로 이동’ 선택")
        if !menuOK {
            unverified.append("⋯ 메뉴의 손쉬운 사용 조작(대체로 직접 요청해 되돌림)")
            requestMove(target, to: .hidden, source: "test-fallback")
        }
        await waitForMoves()
        check(model.moveFeedback?.outcome.kind == .success, "되돌리기 성공 안내 (‘\(model.moveFeedback?.outcome.message ?? "")’)")
        await verifyPlacement(of: target, expected: .hidden, label: "숨김(원래 자리)", check: check)

        // Everything where it started.
        setState(.expandedAll, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(scope: .full)
        let changed = original.filter { id, section in
            model.items.first(where: { $0.id == id }).map { $0.section != section } ?? false
        }
        check(changed.isEmpty, "시험 후 모든 항목이 원래 영역 (바뀐 항목 \(changed.count)개\(changed.isEmpty ? "" : ": \(changed.keys.sorted().joined(separator: ", "))"))")
        setState(.collapsed, restartAutoHide: false, source: "test-end")
        try? await Task.sleep(for: .milliseconds(500))

        note("이동 기록:")
        moveLog.forEach { note("  \($0)") }
        if !unverified.isEmpty { note("확인 못 함: \(unverified.joined(separator: "; "))") }
        finishLayoutEditorTest(lines + [failures == 0 ? "결과: 모두 통과" : "결과: 실패 \(failures)건"])
    }

    /// A fresh full scan (everything shown) and the hiding plan once collapsed must agree with
    /// `expected`.
    private func verifyPlacement(of item: MenuBarItem, expected: MenuBarSection, label: String,
                                 check: (Bool, String) -> Void) async {
        setState(.expandedAll, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(scope: .full)
        let scanned = model.items.first { $0.id == item.id }?.section
        check(scanned == expected, "전체 재스캔에서 \(label) 영역 확인 (\(scanned?.displayName ?? "없음"))")
        setState(.collapsed, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(600))
        if hiding.kind == .assessmentMode, let bundle = item.key.ownerBundleID {
            let concealed = model.visibilityPlan?.concealedBundleIDs.contains(bundle) ?? false
            check(concealed == (expected != .visible), "접힌 상태 숨김 계획과 일치 (숨김 요청 \(concealed ? "있음" : "없음"))")
        }
    }

    /// Clicks the settings window's title bar, as a person would before dragging in it. A window
    /// that is not active spends the first click on activating, and the drag never starts.
    private func bringSettingsWindowForward(note: (String) -> Void) async {
        let nodes = await Self.ownAXNodes()
        let window = nodes.first(where: { $0.role == "AXWindow" && $0.text == "MenuTuck 설정" })
        note("창 \(window.map { "\($0.frame)" } ?? "없음") · 활성 \(NSApp.isActive) · 앞 앱 \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
        if !NSApp.isActive, let window {
            let point = CGPoint(x: window.frame.minX + 120, y: window.frame.minY + 12)
            let under = Self.windowOwner(at: point)
            note("제목 막대 지점 \(Int(point.x)),\(Int(point.y))의 창 소유자: \(under ?? "?")")
            await EventActions.clickRestoringPointer(at: point)
            try? await Task.sleep(for: .milliseconds(500))
        }
        if !NSApp.isActive {
            // Something else covered the title bar (seen: a Dock overlay window). Activate directly.
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.title == "MenuTuck 설정" }?.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(600))
        }
        note("설정 창 활성: \(NSApp.isActive && NSApp.keyWindow?.title == "MenuTuck 설정")")
    }

    /// The owner of the frontmost window at `point` (top-left coordinates).
    static func windowOwner(at point: CGPoint) -> String? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]
        else { return nil }
        for entry in info {
            guard let bounds = entry[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"],
                  CGRect(x: x, y: y, width: w, height: h).contains(point)
            else { continue }
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            return "\(entry[kCGWindowOwnerName as String] as? String ?? "?") (layer \(layer))"
        }
        return nil
    }

    private func waitForMovesIfAny() async {
        let deadline = Date().addingTimeInterval(15)
        try? await Task.sleep(for: .milliseconds(500))
        while (isProcessingMoves || !model.moveStates.isEmpty), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func finishLayoutEditorTest(_ lines: [String]) {
        print(lines.last ?? "")
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? (lines.joined(separator: "\n") + "\n")
            .write(to: library.appendingPathComponent("Logs/MenuTuck/layout-editor-\(stamp).txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    private func captureSettingsWindow(to url: URL) async {
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let window = content.windows.first(where: { $0.owningApplication?.processID == pid && $0.title == "MenuTuck 설정" })
        else { return }
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * 2)
        config.height = Int(window.frame.height * 2)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { return }
        try? png.write(to: url)
    }

    // MARK: Accessibility of MenuTuck's own windows

    struct AXNode: @unchecked Sendable {
        let element: AXUIElement
        let role: String
        /// Description, title or value: whichever names the element.
        let text: String
        /// Global, top-left origin.
        let frame: CGRect
    }

    /// MenuTuck's own Accessibility tree, read off the main thread (the main thread answers).
    static func ownAXNodes() async -> [AXNode] {
        let pid = ProcessInfo.processInfo.processIdentifier
        return await Task.detached { () -> [AXNode] in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 2)
            var nodes: [AXNode] = []
            func visit(_ element: AXUIElement, depth: Int) {
                guard depth < 40, nodes.count < 5000 else { return }
                let role = AXRead.string(element, kAXRoleAttribute) ?? ""
                let text = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute]
                    .compactMap { AXRead.string(element, $0) }.first { !$0.isEmpty } ?? ""
                nodes.append(AXNode(element: element, role: role, text: text, frame: AXRead.frame(element) ?? .zero))
                for child in AXRead.elements(element, kAXChildrenAttribute) { visit(child, depth: depth + 1) }
            }
            for window in AXRead.elements(app, kAXWindowsAttribute) { visit(window, depth: 0) }
            return nodes
        }.value
    }

    /// Opens a menu button through Accessibility and picks the item with `title`, as VoiceOver
    /// does. Returns a short description of what happened, or nil when the item was chosen.
    static func chooseMenuItem(of button: AXUIElement, titled title: String) async -> String? {
        let box = AXNode(element: button, role: "", text: "", frame: .zero)
        let pid = ProcessInfo.processInfo.processIdentifier
        var tried: [String] = []
        for action in [kAXPressAction, kAXShowMenuAction] {
            // Opening the menu returns only when it closes; do not wait for it.
            Task.detached {
                AXUIElementSetMessagingTimeout(box.element, 0.5)
                AXUIElementPerformAction(box.element, action as CFString)
            }
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(150))
                let result = await Task.detached { () -> (pressed: Bool, seen: [String]) in
                    var seen: [String] = []
                    func find(_ element: AXUIElement, depth: Int) -> AXUIElement? {
                        guard depth < 5 else { return nil }
                        for child in AXRead.elements(element, kAXChildrenAttribute) {
                            let role = AXRead.string(child, kAXRoleAttribute) ?? ""
                            // Skip windows: the open menu is a child of the app or of the button.
                            if role == "AXWindow" { continue }
                            if role == "AXMenuItem" {
                                let itemTitle = AXRead.string(child, kAXTitleAttribute) ?? ""
                                seen.append(itemTitle)
                                if itemTitle == title { return child }
                            }
                            if let found = find(child, depth: depth + 1) { return found }
                        }
                        return nil
                    }
                    let app = AXUIElementCreateApplication(pid)
                    AXUIElementSetMessagingTimeout(app, 1)
                    guard let item = find(box.element, depth: 0) ?? find(app, depth: 0) else { return (false, seen) }
                    return (AXUIElementPerformAction(item, kAXPressAction as CFString) == .success, seen)
                }.value
                if result.pressed { return nil }
                if !result.seen.isEmpty { tried.append("\(action): 메뉴 항목 \(result.seen)") }
            }
            tried.append("\(action): 메뉴를 찾지 못함")
            // Close whatever opened before trying the next way.
            let source = CGEventSource(stateID: .hidSystemState)
            CGEvent(keyboardEventSource: source, virtualKey: 0x35, keyDown: true)?.post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: source, virtualKey: 0x35, keyDown: false)?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(300))
        }
        return Array(Set(tried)).sorted().joined(separator: "; ")
    }

    /// A plain mouse drag inside MenuTuck's window (top-left coordinates); puts the pointer back.
    static func dragInWindow(from start: CGPoint, to end: CGPoint) async {
        let source = CGEventSource(stateID: .hidSystemState)
        let original = CGEvent(source: nil)?.location
        func post(_ type: CGEventType, _ point: CGPoint) {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            else { return }
            if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: 1) }
            event.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, start)
        try? await Task.sleep(for: .milliseconds(120))
        post(.leftMouseDown, start)
        try? await Task.sleep(for: .milliseconds(150))
        for step in 1...30 {
            let t = CGFloat(step) / 30
            post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
            try? await Task.sleep(for: .milliseconds(20))
        }
        try? await Task.sleep(for: .milliseconds(250))
        post(.leftMouseUp, end)
        try? await Task.sleep(for: .milliseconds(150))
        if let original { CGWarpMouseCursorPosition(original) }
    }
}
