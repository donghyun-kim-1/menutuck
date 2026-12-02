import AppKit
import MenuTuckCore

/// `MenuTuck --floating-bar-click-test`: opens the floating bar while collapsed and clicks its first
/// item once with a real pointer click, as a person would. Checks that one click is enough, that the
/// item's menu/popover opened, and that the pointer stayed where it clicked.
/// Output: ~/Library/Logs/MenuTuck/floating-bar-click-<timestamp>.txt.
extension AppController {
    func runFloatingBarClickTestAndQuit() async {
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
        let shown = model.items(in: .hidden) + (model.settings.floatingBarIncludesAlwaysHidden ? model.items(in: .alwaysHidden) : [])
        guard let target = shown.first else {
            note("중단: 숨김 영역에 항목이 없습니다.")
            return finishFloatingBarClickTest(lines, failures: failures + 1)
        }
        note("대상: \(target.displayName) (\(target.key.owner))")

        floatingBar.show(anchor: controls.toggleAnchor() ?? NSPoint(x: (NSScreen.main?.visibleFrame.maxX ?? 1200) - 200,
                                                                      y: NSScreen.main?.visibleFrame.maxY ?? 800))
        try? await Task.sleep(for: .milliseconds(600))
        guard let button = floatingBar.screenFrame(of: target.id) else {
            note("중단: 플로팅 바가 열리지 않았습니다.")
            return finishFloatingBarClickTest(lines, failures: failures + 1)
        }
        let click = CGPoint(x: button.midX, y: ScreenGeometry.primaryHeight - button.midY)  // top-left coordinates
        let windowsBefore = WindowList.ownerWindowCount(pid: target.pid)
        let transitionsBefore = transitions.count

        await EventActions.click(at: click)  // the user's single click on the floating bar
        try? await Task.sleep(for: .milliseconds(1500))

        let pointer = CGEvent(source: nil)?.location ?? .zero
        let opened = WindowList.isMenuOpen() || WindowList.ownerWindowCount(pid: target.pid) > windowsBefore
        let revealed = transitions.dropFirst(transitionsBefore).contains { $0.source == "activate" }
        check(revealed, "한 번 클릭으로 동작 (숨김 영역 펼침)")
        check(opened, "메뉴/팝오버 열림")
        check(hypot(pointer.x - click.x, pointer.y - click.y) < 3,
              "커서가 클릭한 자리에 있음 (클릭 \(Int(click.x)),\(Int(click.y)) → 현재 \(Int(pointer.x)),\(Int(pointer.y)))")

        await Self.dismissMenu()
        setState(.collapsed, restartAutoHide: false, source: "test-end")
        finishFloatingBarClickTest(lines, failures: failures)
    }

    private func finishFloatingBarClickTest(_ lines: [String], failures: Int) {
        let summary = failures == 0 ? "결과: 모두 통과" : "결과: 실패 \(failures)건"
        print(summary)
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? ((lines + [summary]).joined(separator: "\n") + "\n")
            .write(to: library.appendingPathComponent("Logs/MenuTuck/floating-bar-click-\(stamp).txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
