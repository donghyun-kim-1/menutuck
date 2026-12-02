import AppKit
import MenuTuckCore

/// `MenuTuck --drag-collapse-test`: reproduces "an item ⌘-dragged into Hidden stays visible on the
/// first collapse". Expands, ⌘-drags one single-item app across the hidden divider with synthetic
/// pointer events (exactly what the user does by hand, with no explicit rescan), collapses at once,
/// and checks that the system was asked to hide that app. Then drags it back.
///
/// Moves the pointer for a few seconds. Output: ~/Library/Logs/MenuTuck/drag-collapse-test-<timestamp>/.
extension AppController {
    func runDragCollapseTestAndQuit() async {
        suspendAutoHideForTests = true
        start()
        await waitForStartup()
        setState(.expandedAll, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(captureImages: false)

        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let directory = library.appendingPathComponent("Logs/MenuTuck/drag-collapse-test-\(stamp)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var lines: [String] = []
        var failures = 0
        func note(_ text: String) { lines.append(text); print(text) }
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            note("\(ok ? "PASS" : "FAIL")  \(text)")
        }
        func snapshot(_ name: String) async {
            for (index, image) in (await captureMenuBarStrips()).enumerated() {
                if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    try? png.write(to: directory.appendingPathComponent("\(name)-display\(index + 1).png"))
                }
            }
        }
        func finish() {
            let summary = failures == 0 ? "결과: 모두 통과" : "결과: 실패 \(failures)건"
            print(summary)
            try? ((lines + [summary]).joined(separator: "\n") + "\n")
                .write(to: directory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }

        note("MenuTuck drag→collapse test — \(Bundle.main.bundlePath)")
        let counts = Dictionary(grouping: model.items, by: { $0.key.owner }).mapValues(\.count)
        guard let target = model.items
                .filter({ $0.section == .visible && !$0.key.owner.hasPrefix("com.apple.")
                    && $0.key.ownerBundleID != nil && counts[$0.key.owner] == 1 })
                .min(by: { $0.frame.minX < $1.frame.minX }),
              let bundle = target.key.ownerBundleID
        else {
            note("중단: 표시 영역에 항목이 하나뿐인 앱이 없습니다.")
            failures += 1
            return finish()
        }
        note("대상: \(target.displayName) (\(bundle)) x=\(Int(target.frame.minX))")

        // 1. The user's gesture: ⌘-drag across the hidden divider…
        guard let plan = try? DragPlan.make(itemFrame: target.frame, from: .visible, to: .hidden, controls: model.controlFrames) else {
            note("중단: 드래그 경로를 만들 수 없습니다.")
            failures += 1
            return finish()
        }
        await EventActions.drag(plan)
        // 2. …and collapse right away, as a person would.
        try? await Task.sleep(for: .milliseconds(150))
        let activationsBefore = assessmentActivationCount
        setState(.collapsed, restartAutoHide: false, source: "test-collapse")
        try? await Task.sleep(for: .seconds(2))
        await snapshot("1-collapsed")
        check(model.items.first { $0.id == target.id }?.section == .hidden, "드래그한 항목이 숨김 영역으로 인식됨")
        check(model.visibilityPlan?.concealedBundleIDs.contains(bundle) == true,
              "첫 접기에서 \(bundle) 숨김 요청 (요청 +\(assessmentActivationCount - activationsBefore)) — 화면은 1-collapsed 캡처")
        note("접기 전 스캔 시간: \(Int(lastScanDuration * 1000)) ms")
        let path = transitions.suffix(3).map { "\($0.from.rawValue)→\($0.to.rawValue)(\($0.source))" }.joined(separator: ", ")
        note("상태 변화: \(path)")

        // 3. Put it back.
        setState(.expandedAll, restartAutoHide: false, source: "test-restore")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(captureImages: false)
        if let current = model.items.first(where: { $0.id == target.id }), current.section != .visible {
            await move(current, to: .visible)
            try? await Task.sleep(for: .milliseconds(500))
            await rescan(captureImages: false)
        }
        check(model.items.first { $0.id == target.id }?.section == .visible, "원래 영역(표시)으로 복원")
        setState(.expanded, restartAutoHide: false, source: "test-end")
        finish()
    }
}
