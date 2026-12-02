import AppKit
import MenuTuckCore

/// `MenuTuck --soak-test [seconds]`: exercises the app for a while (no pointer use) and records
/// memory, to catch leaks and unbounded growth. Toggles the bar every 0.7 s, mixes in full scans and
/// floating-bar opens, samples the physical footprint every 10 s, then idles 25 s so `leaks` can be
/// run against the process. Output: ~/Library/Logs/MenuTuck/soak-test-<timestamp>.txt.
extension AppController {
    func runSoakTestAndQuit() async {
        let seconds = CommandLine.arguments.firstIndex(of: "--soak-test")
            .flatMap { CommandLine.arguments.indices.contains($0 + 1) ? Double(CommandLine.arguments[$0 + 1]) : nil } ?? 90
        suspendAutoHideForTests = true
        start()
        await waitForStartup()

        var lines: [String] = []
        func note(_ text: String) { lines.append(text); print(text) }
        note("MenuTuck soak test — \(Int(seconds)) s — pid \(ProcessInfo.processInfo.processIdentifier)")

        let start = Date()
        var lastSample = Date.distantPast
        var iteration = 0
        var samples: [UInt64] = []
        while Date().timeIntervalSince(start) < seconds {
            iteration += 1
            setState(model.barState.toggled, restartAutoHide: false, source: "soak")
            if iteration.isMultiple(of: 8) { await rescan(scope: .full) }
            if iteration.isMultiple(of: 12) {
                toggleFloatingBar()
                try? await Task.sleep(for: .milliseconds(300))
                toggleFloatingBar()
            }
            try? await Task.sleep(for: .milliseconds(700))
            if Date().timeIntervalSince(lastSample) >= 10 {
                lastSample = Date()
                let footprint = Self.physicalFootprint()
                samples.append(footprint)
                note(String(format: "%5.0f s  iteration %4d  footprint %.1f MB  items %d  transitions %d  events %d",
                            Date().timeIntervalSince(start), iteration, Double(footprint) / 1_048_576,
                            model.items.count, transitions.count, hidingEvents.count))
            }
        }
        setState(.collapsed, restartAutoHide: false, source: "soak-end")
        if let first = samples.dropFirst().first, let last = samples.last {
            note(String(format: "증가량(두 번째 표본 → 마지막): %+.1f MB", (Double(last) - Double(first)) / 1_048_576))
        }
        note("대기 25초 (leaks 검사용)")
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? (lines.joined(separator: "\n") + "\n")
            .write(to: library.appendingPathComponent("Logs/MenuTuck/soak-test-\(stamp).txt"), atomically: true, encoding: .utf8)
        try? await Task.sleep(for: .seconds(25))
        NSApp.terminate(nil)
    }

    /// The kernel's physical footprint for this process (what Activity Monitor shows as Memory).
    static func physicalFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }
}
