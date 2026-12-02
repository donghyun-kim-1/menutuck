import AppKit
import MenuTuckCore

/// `MenuTuck --diagnose`: shows everything, scans, prints a JSON report and quits.
extension AppController {
    func diagnosticsReport() -> DiagnosticsReport {
        DiagnosticsReport(model: model, dividerProbe: controls.dividerProbe())
    }

    func runDiagnosticsAndQuit() async {
        model.hidingBackend = hiding.kind
        setState(.expandedAll, restartAutoHide: false)
        try? await Task.sleep(for: .milliseconds(800))

        // Scan timings: a cold full scan, a second full scan, and a known-owners scan.
        var timings: [String] = []
        for (label, scope) in [("full-1", ScanScope.full), ("full-2", .full), ("known", .known)] {
            await rescan(captureImages: false, scope: scope)
            timings.append("\(label)=\(Int(lastScanDuration * 1000))ms")
        }
        var report = diagnosticsReport()
        report.hitTests["scan-timings"] = timings.joined(separator: " ") + " · items \(model.items.count)"

        // What a click would hit: empty bar space left of all status items, and a few items.
        if let first = model.items.min(by: { $0.frame.minX < $1.frame.minX }) {
            let ownLeft = [model.controlFrames.alwaysHiddenDivider, model.controlFrames.hiddenDivider, model.controlFrames.toggle]
                .compactMap { $0?.minX }.min() ?? first.frame.minX
            let empty = CGPoint(x: min(first.frame.minX, ownLeft) - 80, y: first.frame.midY)
            let points = [("empty-left-of-\(first.displayName)", empty)]
                + model.items.prefix(3).map { ("item-\($0.displayName)", $0.center) }
            for (label, point) in points {
                let hit = MenuBarClickTrigger.hitTest(point)
                report.hitTests[label] = "\(hit.role ?? "nil") → empty=\(MenuBarHitTest.isEmptySpace(found: hit.found, role: hit.role))"
            }
        }
        let json = report.jsonString()
        print(json)
        if let url = DiagnosticsReport.writeToLogs(json) {
            FileHandle.standardError.write(Data("Saved: \(url.path)\n".utf8))
        }
        NSApp.terminate(nil)
    }
}
