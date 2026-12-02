import AppKit

// MenuTuck is an accessory (menu-bar-only) app. `--diagnose` scans once, prints a JSON report
// and quits, which is useful for checking behaviour on a new macOS release.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let arguments = CommandLine.arguments
    let mode: AppDelegate.Mode = arguments.contains("--self-test") ? .selfTest
        : arguments.contains("--assessment-probe") ? .assessmentProbe
        : arguments.contains("--click-test") ? .clickTest
        : arguments.contains("--flicker-test") ? .flickerTest
        : arguments.contains("--drag-collapse-test") ? .dragCollapseTest
        : arguments.contains("--soak-test") ? .soakTest
        : arguments.contains("--autohide-test") ? .autoHideTest
        : arguments.contains("--floating-bar-snapshot") ? .floatingBarSnapshot
        : arguments.contains("--click-methods-test") ? .clickMethodsTest
        : arguments.contains("--floating-bar-click-test") ? .floatingBarClickTest
        : arguments.contains("--floating-bar-hover-test") ? .floatingBarHoverTest
        : arguments.contains("--startup-test") ? .startupTest
        : arguments.contains("--floating-bar-search-test") ? .floatingBarSearchTest
        : arguments.contains("--layout-editor-test") ? .layoutEditorTest
        : arguments.contains("--notification-center-test") ? .notificationCenterTest
        : arguments.contains("--diagnose") ? .diagnose : .normal
    let delegate = AppDelegate(mode: mode)
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    enum Mode {
        case normal
        /// `--diagnose`: read-only scan and JSON report.
        case diagnose
        /// `--self-test`: moves one item into Hidden, checks hiding works, then moves it back.
        case selfTest
        /// `--assessment-probe`: hides one app with macOS 27 assessment mode and captures the bar.
        /// Does not move the pointer.
        case assessmentProbe
        /// `--click-test`: real clicks on the bar; checks each one changes the state exactly once.
        case clickTest
        /// `--flicker-test`: rapid expand/collapse while sampling the bar for flashes of hidden icons.
        case flickerTest
        /// `--drag-collapse-test`: ⌘-drag an item into Hidden, collapse at once, check it hides.
        case dragCollapseTest
        /// `--soak-test [seconds]`: long run with memory sampling, then idles for `leaks`.
        case soakTest
        /// `--autohide-test`: expand, wait without input, check auto-hide fires.
        case autoHideTest
        /// `--floating-bar-snapshot`: pictures of the floating bar in light and dark appearance.
        case floatingBarSnapshot
        /// `--click-methods-test`: which ways of opening an item's menu work without moving the pointer.
        case clickMethodsTest
        /// `--floating-bar-click-test`: one real click on a floating bar item.
        case floatingBarClickTest
        /// `--floating-bar-hover-test`: hover works without a click first.
        case floatingBarHoverTest
        /// `--startup-test`: the collapse after launch hides everything it should.
        case startupTest
        /// `--floating-bar-search-test`: keyboard search on the floating bar.
        case floatingBarSearchTest
        /// `--layout-editor-test`: the settings arrangement editor on the real menu bar (reverted after).
        case layoutEditorTest
        /// `--notification-center-test`: a click on the clock opens Notification Center while hiding.
        case notificationCenterTest
    }

    private let mode: Mode
    private var controller: AppController?

    init(mode: Mode) {
        self.mode = mode
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.anotherInstanceIsRunning() {
            // Two instances would create two sets of dividers and confuse each other.
            let message = "Another MenuTuck instance is running; quit it first."
            Log.app.notice("\(message, privacy: .public)")
            if mode != .normal { FileHandle.standardError.write(Data("\(message)\n".utf8)) }
            NSApp.terminate(nil)
            return
        }
        let controller = AppController(diagnoseOnly: mode != .normal)
        self.controller = controller
        switch mode {
        case .normal: controller.start()
        case .diagnose: Task { await controller.runDiagnosticsAndQuit() }
        case .selfTest: Task { await controller.runSelfTestAndQuit() }
        case .assessmentProbe: Task { await controller.runAssessmentProbeAndQuit() }
        case .clickTest: Task { await controller.runClickTestAndQuit() }
        case .flickerTest: Task { await controller.runFlickerTestAndQuit() }
        case .dragCollapseTest: Task { await controller.runDragCollapseTestAndQuit() }
        case .soakTest: Task { await controller.runSoakTestAndQuit() }
        case .autoHideTest: Task { await controller.runAutoHideTestAndQuit() }
        case .floatingBarSnapshot: Task { await controller.runFloatingBarSnapshotAndQuit() }
        case .clickMethodsTest: Task { await controller.runClickMethodsTestAndQuit() }
        case .floatingBarClickTest: Task { await controller.runFloatingBarClickTestAndQuit() }
        case .floatingBarHoverTest: Task { await controller.runFloatingBarHoverTestAndQuit() }
        case .startupTest: Task { await controller.runStartupTestAndQuit() }
        case .floatingBarSearchTest: Task { await controller.runFloatingBarSearchTestAndQuit() }
        case .layoutEditorTest: Task { await controller.runLayoutEditorTestAndQuit() }
        case .notificationCenterTest: Task { await controller.runNotificationCenterTestAndQuit() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.openSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
    }

    private static func anotherInstanceIsRunning() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { $0.processIdentifier != me && !$0.isTerminated }
    }
}
