import AppKit
import MenuTuckCore

/// End-to-end check on a real menu bar: `MenuTuck --self-test`.
///
/// 1. Shows everything and picks the leftmost visible non-Apple item.
/// 2. ⌘-drags it into the Hidden section.
/// 3. Collapses and checks what moved, and that the toggle and Visible items stayed.
/// 4. Expands again.
/// 5. ⌘-drags the item back to Visible, so the user's layout ends as it started.
///
/// Every phase saves a picture of the menu bar strip (needs Screen Recording) next to the text
/// log in ~/Library/Logs/MenuTuck/self-test-<timestamp>/, because Accessibility frames alone do not
/// prove what is on screen.
extension AppController {
    func runSelfTestAndQuit() async {
        let directory = Self.selfTestDirectory()
        var lines: [String] = []
        var failures = 0
        func note(_ text: String) {
            lines.append(text)
            print(text)
        }
        func check(_ condition: Bool, _ text: String) {
            if !condition { failures += 1 }
            note("\(condition ? "PASS" : "FAIL")  \(text)")
        }
        func settle(_ ms: Int = 700) async {
            try? await Task.sleep(for: .milliseconds(ms))
            await rescan(captureImages: false)
        }
        func onScreen(_ frame: CGRect) -> Bool {
            NSScreen.screens.contains {
                ScreenGeometry.topLeftRect(fromAppKit: $0.frame).insetBy(dx: -1, dy: -1).contains(frame)
            }
        }
        func snapshot(_ phase: String) async {
            let strips = await captureMenuBarStrips()
            for (index, image) in strips.enumerated() {
                let url = directory.appendingPathComponent("\(phase)-display\(index + 1).png")
                if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    try? png.write(to: url)
                }
            }
            let controls = model.controlFrames
            note("  [\(phase)] state=\(model.barState.rawValue) toggle=\(Self.describe(controls.toggle)) "
                + "| =\(Self.describe(controls.hiddenDivider)) ‖ =\(Self.describe(controls.alwaysHiddenDivider)) "
                + "images=\(strips.count)")
            let row = model.items.sorted { $0.frame.minX < $1.frame.minX }
                .map { "\($0.displayName.prefix(12))@\(Int($0.frame.minX))+\(Int($0.frame.width))\(onScreen($0.frame) ? "" : "(off)")" }
            note("      items: " + row.joined(separator: "  "))
        }

        note("MenuTuck self-test — \(ProcessInfo.processInfo.operatingSystemVersionString)")
        note("output: \(directory.path)")
        setState(.expandedAll, restartAutoHide: false)
        await settle(900)
        await snapshot("1-shown")

        check(model.hasAccessibility, "손쉬운 사용 권한")
        check(model.layoutIssues.isEmpty, "배치 문제 없음 \(model.layoutIssues.map(\.rawValue))")
        note(model.hasScreenRecording ? "화면 기록 권한 있음: 단계별 캡처 저장" : "화면 기록 권한 없음: 캡처 생략")
        note("숨기기 방식: \(hidingBackendKind.displayName)")
        // Assessment mode hides whole apps, so pick an app with a single item.
        let itemCounts = Dictionary(grouping: model.items, by: { $0.key.owner }).mapValues(\.count)
        guard model.hasAccessibility, model.layoutIssues.isEmpty,
              let candidate = model.items
                  .filter({ $0.section == .visible && !$0.key.owner.hasPrefix("com.apple.")
                      && $0.key.ownerBundleID != nil && itemCounts[$0.key.owner] == 1 })
                  .min(by: { $0.frame.minX < $1.frame.minX })
        else {
            note("중단: 시험할 항목이 없거나 전제 조건이 맞지 않습니다.")
            finishSelfTest(lines, failures: failures + 1, directory: directory)
            return
        }
        let id = candidate.id
        let anchors = model.items.filter { $0.section == .visible && $0.id != id }
        note("대상: \(candidate.displayName) (\(candidate.key.owner)) x=\(Int(candidate.frame.minX))")

        // 2. Visible → Hidden
        await move(candidate, to: .hidden)
        await settle()
        await snapshot("2-after-move")
        let moved = model.items.first { $0.id == id }
        let didMove = moved?.section == .hidden
        check(didMove, "숨김 영역으로 이동 (x: \(Int(candidate.frame.minX)) → \(moved.map { "\(Int($0.frame.minX))" } ?? "?"))")

        // 3. Collapse
        setState(.collapsed)
        await settle(900)
        await snapshot("3-collapsed")
        check(model.controlFrames.toggle.map(onScreen) ?? false, "접어도 토글은 화면에 남음")
        let stillShown = anchors.filter { anchor in
            model.items.first { $0.id == anchor.id }.map { onScreen($0.frame) } ?? false
        }
        check(stillShown.count == anchors.count, "접어도 표시 영역 항목 유지 (\(stillShown.count)/\(anchors.count), AX 기준)")
        if didMove, hidingBackendKind == .assessmentMode {
            // The system hides without moving items, so AX frames stay put; check the request
            // instead, and the capture for the pixels.
            let bundle = candidate.key.ownerBundleID ?? ""
            check(model.visibilityPlan?.concealedBundleIDs.contains(bundle) == true,
                  "접으면 시스템에 대상 앱 숨김 요청 (\(bundle)) — 실제 화면은 3-collapsed 캡처로 확인")
        } else if didMove {
            let frame = model.items.first { $0.id == id }?.frame
            check(frame.map { !onScreen($0) } ?? true,
                  "접으면 대상이 화면 밖으로 나감 (AX 기준: \(frame.map { "x=\(Int($0.minX))" } ?? "목록에서 사라짐"))")
        } else {
            note("SKIP  접기 숨김 확인: 대상이 숨김 영역에 들어가지 않아 판단 불가 — 캡처로 확인")
        }

        // 4. Expand
        setState(.expanded, restartAutoHide: false)
        await settle(900)
        await snapshot("4-expanded")
        let shownFrame = model.items.first { $0.id == id }?.frame
        check(shownFrame.map(onScreen) ?? false, "펼치면 대상이 보임 \(shownFrame.map { "x=\(Int($0.minX))" } ?? "")")

        // 5. Restore
        if let item = model.items.first(where: { $0.id == id }), item.section != .visible {
            setState(.expandedAll, restartAutoHide: false)
            await settle()
            if let current = model.items.first(where: { $0.id == id }), current.section != .visible {
                await move(current, to: .visible)
                await settle()
            }
        }
        await snapshot("5-restored")
        check(model.items.first { $0.id == id }?.section == .visible, "원래 영역(표시)으로 복원")

        setState(.expanded, restartAutoHide: false)
        finishSelfTest(lines, failures: failures, directory: directory)
    }

    private static func describe(_ frame: CGRect?) -> String {
        guard let frame else { return "-" }
        return "x=\(Int(frame.minX)) w=\(Int(frame.width))"
    }

    private static func selfTestDirectory() -> URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let directory = library.appendingPathComponent("Logs/MenuTuck/self-test-\(stamp)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func finishSelfTest(_ lines: [String], failures: Int, directory: URL) {
        let summary = failures == 0 ? "결과: 모두 통과" : "결과: 실패 \(failures)건"
        print(summary)
        let text = (lines + [summary]).joined(separator: "\n") + "\n"
        try? text.write(to: directory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
