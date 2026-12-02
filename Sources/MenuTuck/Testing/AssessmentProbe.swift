import AppKit
import MenuTuckCore
import MenuTuckPrivate

/// `MenuTuck --assessment-probe`: checks the macOS 27 assessment-mode backend on the real menu bar
/// without touching the pointer.
///
/// 1. Captures the bar.
/// 2. Activates assessment mode allowing every system item and every app except one target app.
/// 3. Captures and scans: the target's items should be gone, everything else should remain.
/// 4. Invalidates, captures and scans again: the target should be back.
///
/// Output: ~/Library/Logs/MenuTuck/assessment-probe-<timestamp>/ (result.txt + PNGs).
extension AppController {
    func runAssessmentProbeAndQuit() async {
        let directory = Self.probeDirectory()
        var lines: [String] = []
        var failures = 0
        func note(_ text: String) { lines.append(text); print(text) }
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            note("\(ok ? "PASS" : "FAIL")  \(text)")
        }
        func snapshot(_ phase: String) async {
            for (index, image) in (await captureMenuBarStrips()).enumerated() {
                if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    try? png.write(to: directory.appendingPathComponent("\(phase)-display\(index + 1).png"))
                }
            }
            let row = model.items.sorted { $0.frame.minX < $1.frame.minX }
                .map { "\($0.displayName.prefix(10))@\(Int($0.frame.minX))" }
            note("  [\(phase)] \(model.items.count) items: \(row.joined(separator: " "))")
        }

        note("MenuTuck assessment probe — \(ProcessInfo.processInfo.operatingSystemVersionString)")
        note("output: \(directory.path)")
        check(MTAssessmentModeSession.isAvailable, "MenuBarClientCore assessment mode 사용 가능")
        setState(.expandedAll, restartAutoHide: false)  // draws MenuTuck's own toggle and dividers
        try? await Task.sleep(for: .milliseconds(600))
        await rescan(captureImages: false)
        await snapshot("1-before")

        if CommandLine.arguments.contains("--compose") {
            // Do two simultaneous assertions combine? A hides app X, B hides app Y.
            let candidates = Dictionary(grouping: model.items.filter {
                $0.section == .visible && !$0.key.owner.hasPrefix("com.apple.") && $0.key.ownerBundleID != nil
            }, by: { $0.key.ownerBundleID! }).filter { $0.value.count == 1 }.keys.sorted()
            guard candidates.count >= 2 else {
                note("중단: 표시 영역에 항목이 하나뿐인 앱이 2개 이상 필요합니다.")
                return finishProbe(lines, failures: failures + 1, directory: directory)
            }
            let x = candidates[0], y = candidates[1]
            let everyone = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
                .union([Bundle.main.bundleIdentifier ?? "dev.menutuck.MenuTuck"])
            let system = (0...8).map { NSNumber(value: $0) }
            func activate(_ session: MTAssessmentModeSession, hiding bundle: String) async -> Error? {
                await withCheckedContinuation { continuation in
                    session.activate(withAllowedSystemItems: system,
                                     allowedBundleIdentifiers: everyone.subtracting([bundle]).sorted()) { continuation.resume(returning: $0) }
                }
            }
            note("X=\(x) · Y=\(y)")
            let a = MTAssessmentModeSession(), b = MTAssessmentModeSession()
            check(await activate(a, hiding: x) == nil, "A 활성화 (X 숨김)")
            try? await Task.sleep(for: .seconds(1.5))
            await snapshot("2-A-only")
            check(await activate(b, hiding: y) == nil, "B 활성화 (Y 숨김) — A는 유지")
            try? await Task.sleep(for: .seconds(1.5))
            await snapshot("3-A-and-B")
            b.invalidate()
            try? await Task.sleep(for: .seconds(1.5))
            await snapshot("4-B-released")
            a.invalidate()
            try? await Task.sleep(for: .seconds(1.5))
            await snapshot("5-all-released")
            note("기대: 2=X 없음, 3=X·Y 모두 없음(합성됨), 4=X 없음·Y 복귀, 5=모두 복귀")
            return finishProbe(lines, failures: failures, directory: directory)
        }

        if CommandLine.arguments.contains("--allow-everything") {
            // Variant B: nothing excluded. Shows whether MenuTuck's own items survive any assertion.
            let all = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
                .union([Bundle.main.bundleIdentifier ?? "dev.menutuck.MenuTuck"])
            let session = MTAssessmentModeSession()
            let error: Error? = await withCheckedContinuation { continuation in
                session.activate(withAllowedSystemItems: (0...8).map { NSNumber(value: $0) },
                                 allowedBundleIdentifiers: all.sorted()) { continuation.resume(returning: $0) }
            }
            check(error == nil, "전부 허용 활성화 \(error.map { $0.localizedDescription } ?? "성공") · 허용 앱 \(all.count)개")
            note("실행 위치: \(Bundle.main.bundlePath)")
            // Items of apps the system has not vetted yet can take a while to come back.
            for seconds in [1, 5, 15] {
                try? await Task.sleep(for: .seconds(seconds == 1 ? 1 : seconds - (seconds == 5 ? 1 : 5)))
                await snapshot("2-allow-everything-\(seconds)s")
            }
            session.invalidate()
            try? await Task.sleep(for: .milliseconds(1000))
            await snapshot("3-released")
            finishProbe(lines, failures: failures, directory: directory)
            return
        }

        guard MTAssessmentModeSession.isAvailable,
              let target = model.items
                  .filter({ !$0.key.owner.hasPrefix("com.apple.") && $0.key.ownerBundleID != nil })
                  .min(by: { $0.frame.minX < $1.frame.minX }),
              let targetBundle = target.key.ownerBundleID
        else {
            note("중단: 사용할 수 없거나 대상 앱이 없습니다.")
            finishProbe(lines, failures: failures + 1, directory: directory)
            return
        }
        let ownBundle = Bundle.main.bundleIdentifier ?? "dev.menutuck.MenuTuck"
        // Variant A: every running app (as MenuTuck does) except the target.
        let otherBundles = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            .union(model.items.compactMap(\.key.ownerBundleID))
            .subtracting([targetBundle, "com.apple.MenuBarAgent"])
            .union([ownBundle])
        let allSystemItems = (0...8).map { NSNumber(value: $0) }
        let targetCount = model.items.filter { $0.key.ownerBundleID == targetBundle }.count
        let othersBefore = model.items.filter { $0.key.ownerBundleID != targetBundle }.map(\.id)
        note("대상 앱: \(target.ownerName) (\(targetBundle)), 항목 \(targetCount)개 · 허용 앱 \(otherBundles.count)개 · 시스템 항목 9개")

        let session = MTAssessmentModeSession()
        let error: Error? = await withCheckedContinuation { continuation in
            session.activate(withAllowedSystemItems: allSystemItems,
                             allowedBundleIdentifiers: Array(otherBundles).sorted()) { continuation.resume(returning: $0) }
        }
        check(error == nil, "활성화 \(error.map { "오류: \($0.localizedDescription)" } ?? "성공")")
        try? await Task.sleep(for: .milliseconds(1200))
        await rescan(captureImages: false)
        await snapshot("2-active")
        let targetVisible = model.items.filter { $0.key.ownerBundleID == targetBundle }
        note("  활성 중 대상 항목(AX): \(targetVisible.map { "x=\(Int($0.frame.minX)) w=\(Int($0.frame.width))" })")
        let othersDuring = Set(model.items.map(\.id))
        let missingOthers = othersBefore.filter { !othersDuring.contains($0) }
        check(missingOthers.isEmpty, "다른 항목 유지 (사라진 항목: \(missingOthers))")

        session.invalidate()
        try? await Task.sleep(for: .milliseconds(1200))
        await rescan(captureImages: false)
        await snapshot("3-released")
        let targetAfter = model.items.filter { $0.key.ownerBundleID == targetBundle }.count
        check(targetAfter == targetCount, "해제 후 대상 항목 복귀 (\(targetAfter)/\(targetCount), AX 기준)")
        note("※ 대상이 실제로 사라졌는지는 2-active 캡처로 확인하세요.")
        finishProbe(lines, failures: failures, directory: directory)
    }

    private static func probeDirectory() -> URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let directory = library.appendingPathComponent("Logs/MenuTuck/assessment-probe-\(stamp)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func finishProbe(_ lines: [String], failures: Int, directory: URL) {
        let summary = failures == 0 ? "결과: 모두 통과" : "결과: 실패 \(failures)건"
        print(summary)
        try? ((lines + [summary]).joined(separator: "\n") + "\n")
            .write(to: directory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
