import AppKit
import MenuTuckCore

/// `MenuTuck --flicker-test`: toggles expanded/collapsed repeatedly (no pointer use) while sampling
/// the menu bar about ten times a second, and flags frames where hidden icons show up although the
/// bar is collapsed and settled. Also prints the timeline of requests to the system.
///
/// Needs at least one item in a hidden section. Output: ~/Library/Logs/MenuTuck/flicker-test-<timestamp>/.
extension AppController {
    private struct Sample {
        let at: Date
        let state: BarState
        let sinceChange: TimeInterval
        let iconColumns: Int
        let image: CGImage
    }

    func runFlickerTestAndQuit() async {
        suspendAutoHideForTests = true
        start()
        await waitForStartup()
        await rescan(captureImages: false, scope: .full)

        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let directory = library.appendingPathComponent("Logs/MenuTuck/flicker-test-\(stamp)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var lines: [String] = []
        func note(_ text: String) { lines.append(text); print(text) }
        func finish() {
            try? (lines.joined(separator: "\n") + "\n").write(to: directory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }

        note("MenuTuck flicker test — \(ProcessInfo.processInfo.operatingSystemVersionString) — \(Bundle.main.bundlePath)")
        let concealed = model.items.filter { $0.section != .visible }
        note("숨김 영역 항목: \(concealed.map { "\($0.displayName)[\($0.section.rawValue)]" }.joined(separator: ", "))")
        guard let anchor = concealed.first ?? model.items.first, !concealed.isEmpty else {
            note("중단: 숨김 영역에 항목이 없습니다. 하나 이상 숨김 영역에 넣고 다시 실행하세요.")
            return finish()
        }
        let anchorPoint = CGPoint(x: anchor.frame.midX, y: anchor.frame.midY)

        setState(.collapsed, restartAutoHide: false, source: "flicker")
        try? await Task.sleep(for: .seconds(1.5))
        // While collapsed the system hides these apps and Accessibility drops them; the list (used by
        // the floating bar) must still contain them.
        await rescan(captureImages: false, scope: .known)
        let listedWhileCollapsed = model.items.filter { $0.section != .visible }.count
        note("접힌 상태 목록의 숨김 항목: \(listedWhileCollapsed)/\(concealed.count)\(listedWhileCollapsed == concealed.count ? " (유지됨)" : " (빠짐!)")")

        let start = Date()
        var lastChange = Date()
        final class Flag { var on = true }
        let sampling = Flag()
        var samples: [Sample] = []
        let sampler = Task { @MainActor in
            while sampling.on {
                let at = Date()
                let state = model.barState
                let since = at.timeIntervalSince(lastChange)
                let strips = await captureMenuBarStripsWithFrames()
                guard model.barState == state else { continue }  // changed mid-capture: ambiguous
                let strip = strips.first { $0.frame.contains(CGPoint(x: anchorPoint.x, y: $0.frame.minY + 1)) } ?? strips.first
                if let strip {
                    samples.append(Sample(at: at, state: state, sinceChange: since,
                                          iconColumns: Self.iconColumns(in: strip.image), image: strip.image))
                }
            }
        }

        let eventsBefore = hidingEvents.count
        let pattern: [Double] = [0.8, 0.8, 0.8, 0.4, 0.4, 0.4, 0.25, 0.25, 0.25]
        var expandTimes: [Date] = [], collapseTimes: [Date] = []
        for (index, interval) in pattern.enumerated() {
            lastChange = Date()
            if index < 3 { expandTimes.append(lastChange) }
            setState(.expanded, restartAutoHide: false, source: "flicker")
            try? await Task.sleep(for: .seconds(interval))
            lastChange = Date()
            if index < 3 { collapseTimes.append(lastChange) }
            setState(.collapsed, restartAutoHide: false, source: "flicker")
            try? await Task.sleep(for: .seconds(interval))
        }
        try? await Task.sleep(for: .seconds(2))  // settled collapsed tail
        sampling.on = false
        _ = await sampler.value

        // Analysis: settled collapsed frames should all look alike.
        let settle: TimeInterval = 0.5
        let collapsedSettled = samples.filter { $0.state == .collapsed && $0.sinceChange >= settle }.map(\.iconColumns).sorted()
        let expandedSettled = samples.filter { $0.state == .expanded && $0.sinceChange >= settle }.map(\.iconColumns).sorted()
        guard !collapsedSettled.isEmpty else {
            note("중단: 안정된 접힘 프레임이 없습니다.")
            return finish()
        }
        let baseline = collapsedSettled[collapsedSettled.count / 2]
        // Upper end of settled expanded frames: the fully drawn expanded bar (late frames pull the median down).
        let expandedRef = expandedSettled.isEmpty ? baseline : expandedSettled[expandedSettled.count * 9 / 10]
        let threshold = baseline + max(8, (expandedRef - baseline) / 3)
        note("프레임 \(samples.count)개 · 아이콘 열 기준값: 접힘 \(baseline), 펼침 \(expandedRef), 깜빡임 판정 > \(threshold)")

        // "Late": still showing hidden icons ≥0.35 s after collapsing, before they first go away
        //   (system latency; a monotonic transition).
        // "Flash": icons coming back after they had already gone in the same collapsed period, or
        //   more icons than the settled expanded bar while expanded (always-hidden items showing).
        var late = 0, flashes = 0
        var periodMinimum = Int.max
        var previousState: BarState?
        let margin = max(8, (expandedRef - baseline) / 3)
        for (index, sample) in samples.enumerated() {
            if sample.state != previousState { periodMinimum = Int.max }
            previousState = sample.state
            periodMinimum = min(periodMinimum, sample.iconColumns)
            var isFlash = false
            if sample.state == .collapsed {
                let settledOnce = periodMinimum <= baseline + 4
                if settledOnce, sample.iconColumns > periodMinimum + margin { isFlash = true }
                else if !settledOnce, sample.sinceChange >= 0.35, sample.iconColumns > threshold { late += 1 }
            } else if sample.sinceChange >= 0.2, sample.iconColumns > expandedRef + margin {
                isFlash = true
            }
            if isFlash {
                flashes += 1
                if flashes <= 6, let png = NSBitmapImageRep(cgImage: sample.image).representation(using: .png, properties: [:]) {
                    try? png.write(to: directory.appendingPathComponent(String(format: "flash-%03d.png", index)))
                }
            }
        }
        note("늦게 반영된 접힘 프레임(시스템 지연) \(late)개")

        // Latency (0.8 s cycles): from the state change to the first frame showing the new state,
        // and the part of it spent until the system confirmed the request.
        func latency(after start: Date, until done: (Sample) -> Bool) -> String {
            guard let hit = samples.first(where: { $0.at >= start && done($0) }) else { return "–" }
            return "\(Int(hit.at.timeIntervalSince(start) * 1000))"
        }
        func confirmation(after start: Date) -> String {
            guard let applied = hidingEvents.first(where: { $0.at >= start && $0.kind.hasPrefix("applied") }) else { return "–" }
            return "\(Int(applied.at.timeIntervalSince(start) * 1000))"
        }
        let expandDone: (Sample) -> Bool = { $0.state == .expanded && $0.iconColumns >= expandedRef - margin }
        let collapseDone: (Sample) -> Bool = { $0.state == .collapsed && $0.iconColumns <= baseline + 4 }
        note("펼침 지연(ms): 화면 " + expandTimes.map { latency(after: $0, until: expandDone) }.joined(separator: "/")
            + " · 시스템 확인 " + expandTimes.map(confirmation).joined(separator: "/"))
        note("접힘 지연(ms): 화면 " + collapseTimes.map { latency(after: $0, until: collapseDone) }.joined(separator: "/")
            + " · 시스템 확인 " + collapseTimes.map(confirmation).joined(separator: "/"))
        let timeline = samples.map { s in
            String(format: "%5.2f%@%d", s.at.timeIntervalSince(start), s.state == .collapsed ? "c" : "e", s.iconColumns)
        }
        note("시간(초)·상태(c=접힘,e=펼침)·아이콘열: " + timeline.joined(separator: " "))
        let events = hidingEvents.dropFirst(eventsBefore).map {
            String(format: "%.2f %@", $0.at.timeIntervalSince(start), $0.kind)
        }
        note("시스템 요청 타임라인: " + events.joined(separator: ", "))
        let replaces = hidingEvents.dropFirst(eventsBefore).filter { $0.kind.hasPrefix("replace") }.count
        // Each toggle should change exactly the hidden-section apps; anything else is churn.
        let toggledApps = Set(model.items.filter { $0.section == .hidden }.compactMap(\.key.ownerBundleID))
        let churn = hidingEvents.dropFirst(eventsBefore).filter { event in
            event.kind.hasPrefix("replace") && !toggledApps.contains { event.kind.contains($0) }
        }.count
        note("숨김 영역 앱 외의 변경이 섞인 요청 \(churn)회")
        note("교체(replace) \(replaces)회 · 접힘 상태 깜빡임 프레임 \(flashes)개")
        note(flashes == 0 ? "결과: 깜빡임 없음" : "결과: 깜빡임 \(flashes)프레임 (flash-*.png)")
        finish()
    }

    /// Columns (in the right 60% of the strip, where status items live) that contain something
    /// clearly different from the bar's background in that row: a cheap "how many icons" measure.
    static func iconColumns(in image: CGImage) -> Int {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let _ = { context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)); return true }(),
              let data = context.data
        else { return 0 }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        func luminance(_ x: Int, _ y: Int) -> Int {
            let i = (y * width + x) * 4
            return (Int(pixels[i]) * 299 + Int(pixels[i + 1]) * 587 + Int(pixels[i + 2]) * 114) / 1000
        }
        let x0 = width * 2 / 5
        let rows = Array(stride(from: height / 5, to: height * 4 / 5, by: 1))
        var reference: [Int: Int] = [:]
        for y in rows {
            var values: [Int] = []
            var x = x0
            while x < width { values.append(luminance(x, y)); x += 8 }
            values.sort()
            reference[y] = values[values.count / 2]
        }
        var columns = 0
        for x in x0..<width where rows.contains(where: { abs(luminance(x, $0) - reference[$0]!) > 70 }) {
            columns += 1
        }
        return columns
    }
}
