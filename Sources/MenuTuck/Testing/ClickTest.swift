import AppKit
import MenuTuckCore

/// `MenuTuck --click-test`: reproduces real clicks to check that every click changes the bar
/// exactly once. Starts the app normally, then alternates clicks on an empty part of the menu bar
/// and on the toggle (when it is visible), recording each state change with its cause, how many
/// times the system was asked to re-hide, and a picture of the bar.
///
/// Moves the pointer for about 15 seconds. Output: ~/Library/Logs/MenuTuck/click-test-<timestamp>/.
extension AppController {
    func runClickTestAndQuit() async {
        suspendAutoHideForTests = true
        start()
        await waitForStartup()
        await rescan(captureImages: false)

        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let directory = library.appendingPathComponent("Logs/MenuTuck/click-test-\(stamp)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var lines: [String] = []
        var failures = 0
        func note(_ text: String) { lines.append(text); print(text) }
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            note("\(ok ? "PASS" : "FAIL")  \(text)")
        }

        note("MenuTuck click test — \(ProcessInfo.processInfo.operatingSystemVersionString) — \(hidingBackendKind.rawValue) — \(Bundle.main.bundlePath)")
        let concealed = model.items.filter { $0.section != .visible }.map { "\($0.displayName)[\($0.section.rawValue)]" }
        note("숨김 영역 항목: \(concealed.isEmpty ? "없음" : concealed.joined(separator: ", "))")
        note("시작 상태: \(model.barState.rawValue) · 토글 위치: \(model.controlFrames.toggle.map { "x=\(Int($0.minX))" } ?? "못 찾음")")

        guard let first = model.items.min(by: { $0.frame.minX < $1.frame.minX }) else {
            note("중단: 항목이 없습니다.")
            return finishClickTest(lines, failures: failures + 1, directory: directory)
        }
        let ownLeft = [model.controlFrames.alwaysHiddenDivider, model.controlFrames.hiddenDivider, model.controlFrames.toggle]
            .compactMap { $0?.minX }.min() ?? first.frame.minX
        let emptyPoint = CGPoint(x: min(first.frame.minX, ownLeft) - 80, y: first.frame.midY)
        note("빈 곳 클릭 지점: (\(Int(emptyPoint.x)), \(Int(emptyPoint.y)))")
        let originalPointer = CGEvent(source: nil)?.location

        for index in 1...8 {
            let before = model.barState
            // Outside /Applications the toggle is hidden while collapsed (see AppLocation).
            let toggleVisible = hidingBackendKind == .dividerLength || AppLocation.isInApplicationsFolder
                || before != .collapsed
            let useToggle = index.isMultiple(of: 2) && toggleVisible && model.controlFrames.toggle != nil
            let point = useToggle
                ? CGPoint(x: model.controlFrames.toggle!.midX, y: model.controlFrames.toggle!.midY) : emptyPoint
            let kind = useToggle ? "토글" : "빈 곳"
            let transitionsBefore = transitions.count
            let activationsBefore = assessmentActivationCount

            await EventActions.click(at: point)
            try? await Task.sleep(for: .milliseconds(1500))

            let new = transitions.dropFirst(transitionsBefore)
            let path = new.map { "\($0.from.rawValue)→\($0.to.rawValue)(\($0.source))" }.joined(separator: ", ")
            let ok = new.count == 1 && new.first?.to == before.toggled
            check(ok, "#\(index) \(kind) 클릭: \(before.rawValue) → \(model.barState.rawValue) · 변화 \(new.count)회 [\(path)] · 숨김 요청 +\(assessmentActivationCount - activationsBefore)")

            for (display, image) in (await captureMenuBarStrips()).enumerated() {
                if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    try? png.write(to: directory.appendingPathComponent(String(format: "%02d-%@-display%d.png", index, useToggle ? "toggle" : "empty", display + 1)))
                }
            }
        }

        if let originalPointer { CGWarpMouseCursorPosition(originalPointer) }
        setState(.expandedAll, restartAutoHide: false, source: "test-end")
        finishClickTest(lines, failures: failures, directory: directory)
    }

    private func finishClickTest(_ lines: [String], failures: Int, directory: URL) {
        let summary = failures == 0 ? "결과: 모두 통과" : "결과: 실패 \(failures)건"
        print(summary)
        try? ((lines + [summary]).joined(separator: "\n") + "\n")
            .write(to: directory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
