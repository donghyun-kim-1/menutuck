import AppKit
import MenuTuckCore

/// `MenuTuck --startup-test [--simulate-late-items=N] [--simulate-missing-app=<bundle ID>|auto] [--simulate-notch]`:
/// launches the normal way and checks that the startup collapse hid every app that belongs in a
/// hidden section, compared with a full scan made afterwards. The options make the startup scans
/// incomplete on purpose: N scans that miss every other app, or one hidden app never seen at all
/// (then only the sections remembered from the previous launch can hide it), or the always-hidden
/// divider and its apps dropped off the bar as on a notched display.
/// Output: ~/Library/Logs/MenuTuck/startup-<timestamp>.txt.
extension AppController {
    func runStartupTestAndQuit() async {
        let arguments = CommandLine.arguments
        func value(_ name: String) -> String? {
            arguments.first { $0.hasPrefix("--\(name)=") }.map { String($0.dropFirst(name.count + 3)) }
        }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let rememberedConcealed = bundleSectionMemory.filter { $0.value != .visible && running.contains($0.key) }.keys.sorted()
        simulatedLateScans = value("simulate-late-items").flatMap(Int.init) ?? 0
        if let missing = value("simulate-missing-app") {
            simulatedMissingApp = missing == "auto" ? rememberedConcealed.first : missing
        }
        simulatedNotch = arguments.contains("--simulate-notch")
        let alwaysHiddenBefore = bundleSectionMemory.filter { $0.value == .alwaysHidden && running.contains($0.key) }.keys.sorted()

        var lines: [String] = []
        var failures = 0
        func note(_ text: String) { lines.append(text); print(text) }
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            note("\(ok ? "PASS" : "FAIL")  \(text)")
        }
        note("저장된 숨김 앱(실행 중): \(rememberedConcealed.count)개")
        if simulatedLateScans > 0 { note("모의: 처음 \(simulatedLateScans)번 스캔에서 앱 절반 누락") }
        if let missing = simulatedMissingApp { note("모의: 시작 중 스캔에서 \(missing) 항상 누락") }
        if simulatedNotch { note("모의: 시작 중 스캔에서 항상 숨김 구분자와 그 왼쪽 항목 누락(노치)") }

        suspendAutoHideForTests = true
        let launchedAt = Date()
        start()
        await waitForStartup()
        let startupPlan = model.visibilityPlan
        let stateAfterStartup = model.barState
        note(String(format: "시작 정리까지 %.1f초", Date().timeIntervalSince(launchedAt) - 0.5))
        startupLog.forEach { note("  \($0)") }

        let attempts = startupLog.filter { $0.hasPrefix("#") }.count
        if simulatedNotch {
            let kept = alwaysHiddenBefore.filter { bundleSectionMemory[$0] == .alwaysHidden }
            check(kept.count == alwaysHiddenBefore.count,
                  "‘항상 숨김’ 앱 기억 유지 (\(kept.count)/\(alwaysHiddenBefore.count))")
            check(startupLog.contains { $0.contains("‖ 안 보임") && $0.hasSuffix("collapse") },
                  "항상 숨김 구분자 없이도 접음")
        }
        check(stateAfterStartup == .collapsed, "시작 후 접힘")
        check(attempts >= 2 + simulatedLateScans, "같은 배치가 두 번 연속 확인된 뒤에 접음 (스캔 \(attempts)회)")

        // What collapsing should hide, measured afterwards with everything shown.
        setState(.expandedAll, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(scope: .full)
        setState(.collapsed, restartAutoHide: false, source: "test")
        try? await Task.sleep(for: .milliseconds(600))
        let expected = model.visibilityPlan?.concealedBundleIDs ?? []
        let hiddenAtStartup = startupPlan?.concealedBundleIDs ?? []
        let missed = expected.subtracting(hiddenAtStartup)
        check(!expected.isEmpty, "확인할 숨김 앱이 있음 (\(expected.count)개)")
        check(missed.isEmpty, "숨겨야 할 앱을 시작 시 모두 숨김 (시작 \(hiddenAtStartup.count)개 / 기준 \(expected.count)개\(missed.isEmpty ? "" : ", 빠짐: \(missed.sorted().joined(separator: ", "))"))")
        if let missing = simulatedMissingApp {
            check(hiddenAtStartup.contains(missing), "스캔에서 빠진 \(missing)도 저장된 기억으로 숨김")
        }
        let stored = sectionMemoryStore.load()
        let notStored = expected.filter { (stored[$0] ?? .visible) == .visible }
        check(notStored.isEmpty, "앱별 영역이 디스크에 저장됨\(notStored.isEmpty ? "" : " (없음: \(notStored.sorted().joined(separator: ", ")))")")

        let summary = failures == 0 ? "결과: 모두 통과" : "결과: 실패 \(failures)건"
        print(summary)
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? ((lines + [summary]).joined(separator: "\n") + "\n")
            .write(to: library.appendingPathComponent("Logs/MenuTuck/startup-\(stamp).txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
