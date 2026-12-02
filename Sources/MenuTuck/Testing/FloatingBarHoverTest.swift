import AppKit
import MenuTuckCore
import ScreenCaptureKit

/// `MenuTuck --floating-bar-hover-test`: opens the floating bar and, without clicking, moves the
/// pointer over the first item and away again. Checks that hover is seen right away (it used to need
/// a click first) and saves a picture of the hovered state.
/// Output: ~/Library/Logs/MenuTuck/floating-bar-hover-<timestamp>.txt and floating-bar-hovered.png.
extension AppController {
    func runFloatingBarHoverTestAndQuit() async {
        suspendAutoHideForTests = true
        start()
        await waitForStartup()
        // Same preparation as the click test: a full scan while expanded so the hidden items are known.
        setState(.expandedAll, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(scope: .full)
        setState(.collapsed, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(captureImages: false, scope: .known)

        var lines: [String] = []
        var failures = 0
        func note(_ text: String) { lines.append(text); print(text) }
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            note("\(ok ? "PASS" : "FAIL")  \(text)")
        }
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Logs/MenuTuck", isDirectory: true)
        func finish() {
            let summary = failures == 0 ? "결과: 모두 통과" : "결과: 실패 \(failures)건"
            print(summary)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            try? ((lines + [summary]).joined(separator: "\n") + "\n")
                .write(to: logs.appendingPathComponent("floating-bar-hover-\(stamp).txt"), atomically: true, encoding: .utf8)
            floatingBar.close()
            NSApp.terminate(nil)
        }

        let shown = model.items(in: .hidden)
            + (model.settings.floatingBarIncludesAlwaysHidden && model.settings.alwaysHiddenSectionEnabled
                ? model.items(in: .alwaysHidden) : [])
        guard !shown.isEmpty else {
            note("중단: 숨김 영역에 항목이 없습니다.")
            failures += 1
            return finish()
        }
        let original = CGEvent(source: nil)?.location ?? .zero
        // As in real use: another app is frontmost and MenuTuck stays in the background.
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
        try? await Task.sleep(for: .milliseconds(500))
        note("조건: MenuTuck 활성=\(NSApp.isActive), 앞 앱=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
        if CommandLine.arguments.contains("--via-menu"), let toggle = model.controlFrames.toggle {
            // The toggle's menu → "플로팅 바 열기", with a real right-click and the arrow keys.
            note("경로: 토글 메뉴")
            let point = CGPoint(x: toggle.midX, y: toggle.midY)
            let source = CGEventSource(stateID: .hidSystemState)
            Self.movePointer(to: point)
            try? await Task.sleep(for: .milliseconds(150))
            for type in [CGEventType.rightMouseDown, .rightMouseUp] {
                CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .right)?
                    .post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(60))
            }
            try? await Task.sleep(for: .milliseconds(500))
            for key: CGKeyCode in [125, 125, 125, 36] {  // ↓ ↓ ↓ ⏎
                CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)?.post(tap: .cghidEventTap)
                CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(120))
            }
        } else {
            note("경로: 단축키")
            toggleFloatingBar()
        }
        try? await Task.sleep(for: .milliseconds(500))
        guard let frame = floatingBar.panelFrame, let first = floatingBar.screenFrame(of: shown[0].id) else {
            note("중단: 플로팅 바가 열리지 않았습니다.")
            failures += 1
            return finish()
        }
        func topLeft(_ rect: NSRect) -> CGPoint { CGPoint(x: rect.midX, y: ScreenGeometry.primaryHeight - rect.midY) }
        let firstItem = topLeft(first)
        let outside = CGPoint(x: frame.minX - 60, y: firstItem.y)

        Self.movePointer(to: outside)
        try? await Task.sleep(for: .milliseconds(300))
        check(floatingBar.hoveredItemID == nil, "바깥에서는 마우스 오버 없음")

        Self.movePointer(to: firstItem)  // no click
        try? await Task.sleep(for: .milliseconds(400))
        check(floatingBar.hoveredItemID == shown.first?.id,
              "클릭 없이 첫 아이콘 위에서 바로 마우스 오버 감지 (\(floatingBar.hoveredItemID ?? "없음"))")
        if let number = floatingBar.windowNumber,
           let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
           let window = content.windows.first(where: { $0.windowID == CGWindowID(number) })
        {
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width * 2)
            config.height = Int(window.frame.height * 2)
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config),
               let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            {
                try? png.write(to: logs.appendingPathComponent("floating-bar-hovered.png"))
            }
        }

        if shown.count > 1, let second = floatingBar.screenFrame(of: shown[1].id) {
            Self.movePointer(to: topLeft(second))
            try? await Task.sleep(for: .milliseconds(300))
            check(floatingBar.hoveredItemID == shown[1].id,
                  "옆 아이콘으로 옮기면 그 아이콘만 마우스 오버 (\(floatingBar.hoveredItemID ?? "없음"))")
        }

        Self.movePointer(to: outside)
        try? await Task.sleep(for: .milliseconds(300))
        check(floatingBar.hoveredItemID == nil, "아이콘에서 벗어나면 마우스 오버 해제")

        Self.movePointer(to: original)
        finish()
    }

    /// A real pointer move (generates mouse-moved events, unlike warping the cursor).
    static func movePointer(to point: CGPoint) {
        CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
}
