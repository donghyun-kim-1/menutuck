import AppKit
import MenuTuckCore
import ScreenCaptureKit

/// `MenuTuck --floating-bar-search-test`: with another app in front, opens the floating bar the way
/// the shortcut does and drives it from the keyboard only: typing reaches the search field, Esc
/// clears it, a name finds the item, ↓/↑ move the selection, ↵ opens the item. The pointer is not
/// moved. Output: ~/Library/Logs/MenuTuck/floating-bar-search-<timestamp>.txt and
/// floating-bar-search.png.
extension AppController {
    func runFloatingBarSearchTestAndQuit() async {
        suspendAutoHideForTests = true
        start()
        await waitForStartup()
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
                .write(to: logs.appendingPathComponent("floating-bar-search-\(stamp).txt"), atomically: true, encoding: .utf8)
            floatingBar.close()
            NSApp.terminate(nil)
        }
        func key(_ code: CGKeyCode) async {
            let source = CGEventSource(stateID: .hidSystemState)
            CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(250))
        }

        // A hidden item that its own name prefix finds first.
        let hidden = model.items.filter { $0.section != .visible }
        let candidates = model.items.map {
            ItemSearch.Candidate(id: $0.id, name: $0.displayName, ownerName: $0.ownerName, bundleID: $0.key.ownerBundleID)
        }
        let picked = hidden.lazy.compactMap { item -> (MenuBarItem, String)? in
            for length in 2...max(2, item.displayName.count) {
                let prefix = String(item.displayName.prefix(length))
                if ItemSearch.rank(prefix, in: candidates).first == item.id { return (item, prefix) }
            }
            return nil
        }.first
        guard let (target, query) = picked else {
            note("중단: 이름으로 찾을 숨김 항목이 없습니다.")
            failures += 1
            return finish()
        }
        note("대상: \(target.displayName) (\(target.key.owner)) · 검색어 ‘\(query)’")

        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
        try? await Task.sleep(for: .milliseconds(500))
        let pointer = NSEvent.mouseLocation
        let pointerTopLeft = CGEvent(source: nil)?.location ?? .zero
        toggleFloatingBar(onPointerScreen: true)  // what the shortcut does
        try? await Task.sleep(for: .milliseconds(600))
        guard let frame = floatingBar.panelFrame else {
            note("중단: 플로팅 바가 열리지 않았습니다.")
            failures += 1
            return finish()
        }
        let pointerScreen = NSScreen.screens.first { FloatingBarPlacement.contains($0.frame, pointer) }
        check(pointerScreen.map { $0.frame.contains(frame) } ?? false,
              "단축키로 열면 포인터가 있는 화면에 표시 (화면 \(NSScreen.screens.count)개)")

        await key(18)  // "1": a digit, the same under any input source
        check(floatingBar.query == "1", "다른 앱이 앞에 있어도 바로 입력됨 (‘\(floatingBar.query)’)")
        await key(0x35)  // Esc
        check(floatingBar.query.isEmpty && floatingBar.isVisible, "Esc: 검색어만 지우고 바는 유지")

        floatingBar.query = query
        try? await Task.sleep(for: .milliseconds(300))
        let results = floatingBar.visibleItemIDs
        check(results.first == target.id && floatingBar.selectedItemID == target.id,
              "‘\(query)’ → 첫 결과로 선택됨 (결과 \(results.count)개)")
        if results.count > 1 {
            await key(0x7D)  // ↓
            check(floatingBar.selectedItemID == results[1], "↓: 다음 결과 선택")
            await key(0x7E)  // ↑
            check(floatingBar.selectedItemID == target.id, "↑: 다시 첫 결과")
        }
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
                try? png.write(to: logs.appendingPathComponent("floating-bar-search.png"))
            }
        }

        let windowsBefore = WindowList.ownerWindowCount(pid: target.pid)
        let transitionsBefore = transitions.count
        await key(0x24)  // ↵
        try? await Task.sleep(for: .milliseconds(1500))
        let opened = WindowList.isMenuOpen() || WindowList.ownerWindowCount(pid: target.pid) > windowsBefore
        let revealed = transitions.dropFirst(transitionsBefore).contains { $0.source == "activate" }
        check(!floatingBar.isVisible && revealed, "↵: 바를 닫고 항목을 펼쳐 누름")
        check(opened, "메뉴/팝오버 열림")
        let now = CGEvent(source: nil)?.location ?? .zero
        check(hypot(now.x - pointerTopLeft.x, now.y - pointerTopLeft.y) < 3, "포인터는 그대로")

        await Self.dismissMenu()
        setState(.collapsed, restartAutoHide: false, source: "test-end")
        finish()
    }
}
