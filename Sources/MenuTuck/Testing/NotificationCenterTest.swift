import AppKit
import ApplicationServices
import MenuTuckCore

/// `MenuTuck --notification-center-test [--raw]`: a click on the menu bar clock, and one on the
/// top-right corner, each open and then close Notification Center while MenuTuck hides apps,
/// without the hidden items showing, and hiding is back on afterwards.
/// `--raw` turns MenuTuck's replay off to show what macOS does on its own.
/// Clicks the clock like a person would; the pointer is put back after every click.
/// Output: ~/Library/Logs/MenuTuck/notification-center-<timestamp>.txt.
extension AppController {
    func runNotificationCenterTestAndQuit() async {
        start()
        await waitForStartup()
        let raw = CommandLine.arguments.contains("--raw")
        if raw { clockBridgeDisabledForTests = true }
        var lines: [String] = []
        func note(_ text: String) { lines.append(text); print(text) }
        note("MenuTuck notification center test\(raw ? " (--raw: 대신 클릭 끔)" : "") — backend \(hiding.kind.rawValue), state \(model.barState.rawValue)")

        guard let clock = Self.clockElement(), let frame = Self.frame(of: clock) else {
            note("결과: 시계 항목을 찾지 못함")
            return finish(lines, name: "notification-center")
        }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let concealing = { (self.hiding as? AssessmentModeHiding)?.isConcealing ?? false }
        note("시계 위치: \(frame), 숨김 요청 켜짐: \(concealing())")

        // Icon columns in the menu bar strip that holds the clock: more columns = hidden icons showing.
        func columns() async -> Int? {
            let strips = await captureMenuBarStripsWithFrames()
            guard let strip = strips.first(where: { $0.frame.contains(CGPoint(x: point.x, y: $0.frame.minY + 1)) }) ?? strips.first
            else { return nil }
            return Self.iconColumns(in: strip.image)
        }
        var baselineSamples: [Int] = []
        for _ in 0..<5 { if let c = await columns() { baselineSamples.append(c) } }
        let baseline = baselineSamples.sorted().dropFirst(baselineSamples.count / 2).first
        note("메뉴 막대 아이콘 열 기준값(접힘): \(baseline.map(String.init) ?? "캡처 안 됨")")

        menuBarCover.visibleToCaptures = true
        // The top-right corner of the display that shows the clock.
        let corner = Self.menuBarScreens().first { $0.frame.contains(point) }
            .map { CGPoint(x: $0.frame.maxX - 1, y: $0.frame.minY) } ?? point
        note("가로채기: \(clockInterceptor.isRunning ? "켜짐" : "꺼짐(보조 감시 사용)"), 모서리: \(corner)")

        let pointerAtStart = CGEvent(source: nil)?.location
        defer { if let pointerAtStart { CGWarpMouseCursorPosition(pointerAtStart) } }
        var failures = 0

        // Baseline: how long the system itself takes, with nothing hidden.
        if !raw, !CommandLine.arguments.contains("--skip-baseline") {
            setState(.expandedAll, source: "test")
            try? await Task.sleep(for: .milliseconds(1500))
            let start = Date()
            Self.userClick(at: point)
            var seen: TimeInterval?
            while Date().timeIntervalSince(start) < 2, seen == nil {
                if WindowList.notificationCenterPanelCount() > 0 { seen = Date().timeIntervalSince(start) }
                try? await Task.sleep(for: .milliseconds(10))
            }
            note("기준(숨김 없음) 열림: \(seen.map { String(format: "%.2f초", $0) } ?? "확인 안 됨")")
            try? await Task.sleep(for: .milliseconds(800))
            Self.userClick(at: point)
            try? await Task.sleep(for: .milliseconds(1000))
            setState(.collapsed, source: "test")
            try? await Task.sleep(for: .milliseconds(1500))
        }

        // `--hold-probe`: open once, then only watch (no clicks) and log every change.
        if CommandLine.arguments.contains("--hold-probe") {
            for attempt in 1...3 {
                let eventsBefore = hidingEvents.count
                let start = Date()
                Self.userClick(at: point)
                var open = WindowList.notificationCenterPanelCount() > 0
                var changes: [String] = []
                while Date().timeIntervalSince(start) < 8 {
                    try? await Task.sleep(for: .milliseconds(20))
                    let now = WindowList.notificationCenterPanelCount() > 0
                    if now != open {
                        open = now
                        changes.append(String(format: "%@ %.2f초", now ? "열림" : "닫힘", Date().timeIntervalSince(start)))
                    }
                }
                let events = hidingEvents.dropFirst(eventsBefore).map { String(format: "%@ %.2f", $0.kind.prefix(12) as CVarArg, $0.at.timeIntervalSince(start)) }
                note("관찰 \(attempt): \(changes.joined(separator: " → ")) | 숨김 요청: \(events.joined(separator: ", "))")
                if WindowList.notificationCenterPanelCount() > 0 { Self.userClick(at: point) }
                try? await Task.sleep(for: .seconds(2))
            }
            note("기록: " + clockLog.joined(separator: " | "))
            return finish(lines, name: "notification-center")
        }

        let rounds = CommandLine.arguments.first { $0.hasPrefix("--repeat=") }.flatMap { Int($0.dropFirst(9)) } ?? 1
        let oneRound: [(String, CGPoint, Bool)] = [("시계로 열기", point, true), ("시계로 닫기", point, false),
                                                    ("모서리로 열기", corner, true), ("모서리로 닫기", corner, false)]
        let round = CommandLine.arguments.contains("--clock-only") ? Array(oneRound.prefix(2)) : oneRound
        let steps = Array(repeating: round, count: rounds).flatMap { $0 }
        for (step, target, wantOpen) in steps {
            let eventsBefore = hidingEvents.count
            let panelsAtStart = WindowList.notificationCenterPanelCount()
            if (panelsAtStart > 0) == wantOpen { note("\(step): 시작 전 알림 센터가 이미 \(wantOpen ? "열려" : "닫혀") 있음 (패널 \(panelsAtStart))") }
            let start = Date()
            Self.userClick(at: target)
            let rest = CGEvent(source: nil)?.location ?? .zero  // where the pointer was put back
            var seenAfter: TimeInterval?
            var peak = 0
            var pointerMoved: CGFloat = 0
            while Date().timeIntervalSince(start) < 3 {
                if let c = await columns() { peak = max(peak, c) }
                if let now = CGEvent(source: nil)?.location { pointerMoved = max(pointerMoved, hypot(now.x - rest.x, now.y - rest.y)) }
                if (WindowList.notificationCenterPanelCount() > 0) == wantOpen, seenAfter == nil {
                    seenAfter = Date().timeIntervalSince(start)
                }
            }
            // Hidden items showing add a few hundred columns; the clock's digits change a few.
            let flashed = baseline.map { peak > $0 + 40 } ?? false
            note("  알림 센터 창: \(WindowList.notificationCenterWindowFrames().map { "\(Int($0.width))x\(Int($0.height))@\(Int($0.minX)),\(Int($0.minY))" })")
            try? await Task.sleep(for: .milliseconds(300))
            let events = hidingEvents.dropFirst(eventsBefore)
            let suspendAt = events.first { $0.kind == "suspend" }?.at
            let reAt = events.first { $0.kind.hasPrefix("activate") }?.at
            let gap = suspendAt.flatMap { s in reAt.map { String(format: "%.0f ms", $0.timeIntervalSince(s) * 1000) } } ?? "-"
            // It must still be in the wanted state at the end (not opened and closed again).
            let stayed = (WindowList.notificationCenterPanelCount() > 0) == wantOpen
            let ok = seenAfter != nil && stayed && concealing() && pointerMoved < 2
            if !ok { failures += 1 }
            note("\(step): \(ok ? "PASS" : "FAIL") — 알림 센터 \(wantOpen ? "열림" : "닫힘") \(seenAfter.map { String(format: "%.2f초", $0) } ?? "확인 안 됨")\(stayed ? "" : " 뒤 되돌아감"), 숨김 다시 켜짐: \(concealing()), 숨김 해제 시간: \(gap), 아이콘 열 최대 \(peak)/기준 \(baseline ?? -1)\(flashed ? " → 숨긴 항목이 보임" : " → 깜빡임 없음"), 커서 이동 \(Int(pointerMoved))pt")
            try? await Task.sleep(for: .milliseconds(800))
        }
        // Two quick clicks: the second must not be lost (open, then close again).
        let logBefore = clockLog.count
        Self.userClick(at: point)
        try? await Task.sleep(for: .milliseconds(250))
        Self.userClick(at: point)
        try? await Task.sleep(for: .seconds(4))
        let handled = clockLog.dropFirst(logBefore).filter { $0.hasPrefix("open") || $0.hasPrefix("close") }.count
        let doubleOK = handled == 2 && WindowList.notificationCenterPanelCount() == 0 && concealing()
        if !doubleOK { failures += 1 }
        note("빠른 두 번 클릭: \(doubleOK ? "PASS" : "FAIL") — 처리 \(handled)회, 마지막 알림 센터 \(WindowList.notificationCenterPanelCount() > 0 ? "열림" : "닫힘")")

        if WindowList.notificationCenterPanelCount() > 0 {
            Self.pressEscape()
            try? await Task.sleep(for: .milliseconds(800))
        }
        note("기록: " + clockLog.joined(separator: " | "))
        note("결과: \(failures == 0 ? "PASS" : "FAIL \(failures)건"), 마지막 알림 센터 패널 \(WindowList.notificationCenterPanelCount())")
        finish(lines, name: "notification-center")
    }

    private func finish(_ lines: [String], name: String) {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? (lines.joined(separator: "\n") + "\n")
            .write(to: library.appendingPathComponent("Logs/MenuTuck/\(name)-\(stamp).txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    private nonisolated static func clockElement() -> AXUIElement? {
        // macOS 27 draws the clock in MenuBarAgent; earlier versions in Control Center.
        for bundle in [SystemMenuExtra.agentBundleID, "com.apple.controlcenter"] {
            guard let owner = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { continue }
            let app = AXUIElementCreateApplication(owner.processIdentifier)
            var roots = AXRead.elements(app, kAXChildrenAttribute)
            if let extras = AXRead.batch(app, [kAXExtrasMenuBarAttribute])[kAXExtrasMenuBarAttribute],
               CFGetTypeID(extras) == AXUIElementGetTypeID() { roots.insert(extras as! AXUIElement, at: 0) }
            if let clock = findClock(in: roots, depth: 0) { return clock }
        }
        return nil
    }

    private nonisolated static func findClock(in elements: [AXUIElement], depth: Int) -> AXUIElement? {
        for element in elements {
            if SystemMenuExtra.isClock(identifier: AXRead.string(element, kAXIdentifierAttribute)) { return element }
            if depth < 4, let found = findClock(in: AXRead.elements(element, kAXChildrenAttribute), depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    private nonisolated static func frame(of element: AXUIElement) -> CGRect? {
        var p: AnyObject?, s: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &s) == .success
        else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    /// A click like a person's: not marked as MenuTuck's own, so the interceptor sees it. The
    /// pointer stays where it clicked, as a person's would.
    private nonisolated static func userClick(at point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(30_000)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
            usleep(50_000)
        }
    }

    private nonisolated static func pressEscape() {
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
    }
}
