import AppKit
import MenuTuckCore

/// `MenuTuck --autohide-test`: expands as a click would, then waits without touching the pointer and
/// checks that auto-hide collapses the bar after the configured delay. Logs every auto-hide
/// decision with its inputs. Output: ~/Library/Logs/MenuTuck/autohide-test-<timestamp>.txt.
extension AppController {
    func runAutoHideTestAndQuit() async {
        start()
        await waitForStartup()
        var lines: [String] = []
        func note(_ text: String) { lines.append(text); print(text) }
        let delay = model.settings.autoHideDelay
        note("MenuTuck auto-hide test — delay \(Int(delay)) s — pointer in menu bar: \(ScreenGeometry.isMouseInMenuBar())")

        let start = Date()
        setState(.expanded, source: "test-expand")  // restartAutoHide defaults to true, as for a click
        var collapsedAfter: TimeInterval?
        while Date().timeIntervalSince(start) < delay + 6 {
            try? await Task.sleep(for: .milliseconds(250))
            if model.barState == .collapsed, collapsedAfter == nil {
                collapsedAfter = Date().timeIntervalSince(start)
            }
        }
        note("결정 기록:")
        for line in autoHide.decisions { note("  \(line)") }
        note("상태 변화: " + transitions.suffix(4).map { "\($0.from.rawValue)→\($0.to.rawValue)(\($0.source))" }.joined(separator: ", "))
        if let collapsedAfter {
            note(String(format: "결과: %.1f초 뒤 자동으로 접힘 (설정 %d초)", collapsedAfter, Int(delay)))
        } else {
            note("결과: 실패 — \(Int(delay + 6))초 동안 접히지 않음")
        }
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? (lines.joined(separator: "\n") + "\n")
            .write(to: library.appendingPathComponent("Logs/MenuTuck/autohide-test-\(stamp).txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
