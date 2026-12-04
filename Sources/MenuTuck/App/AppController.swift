import AppKit
import MenuTuckCore

/// Owns every subsystem and the bar state. Behaviour is split by concern:
/// - `AppController+Scanning`: reading the menu bar, remembering sections, item pictures
/// - `AppController+Actions`: clicking and moving items, settings, hot keys, floating bar
/// - `AppController+Menu`: the toggle's context menu
/// - `Testing/`: diagnostic and on-device test modes
@MainActor
final class AppController: NSObject {
    let model: AppModel
    let isDiagnosticRun: Bool

    // MARK: Subsystems

    let settingsStore = SettingsStore(store: UserDefaults.standard)
    let sectionMemoryStore = SectionMemoryStore(store: UserDefaults.standard)
    let controls = ControlItems()
    let scanner = AccessibilityScanner()
    let capturer = MenuBarImageCapturer()
    let imageCache = ItemImageCache()
    let autoHide = AutoHideController()
    let hotKeys = HotKeyCenter()
    let clickTrigger = MenuBarClickTrigger()
    lazy var floatingBar = FloatingBarController(controller: self)
    lazy var settingsWindow = SettingsWindowController(controller: self)
    lazy var hiding: HidingBackend = HidingBackendFactory.make(controls: controls)

    // MARK: State-change bookkeeping

    var debouncer = TriggerDebouncer()

    struct Transition {
        let at: Date
        let from: BarState
        let to: BarState
        let source: String
    }

    /// Recent state changes with their cause (bounded), for diagnosing flapping.
    var transitions: [Transition] = []
    /// Test modes turn auto-hide off so it cannot interfere with what they measure.
    var suspendAutoHideForTests = false

    // MARK: Scan bookkeeping (see AppController+Scanning)

    var scanGeneration = 0
    var pendingRescan: Task<Void, Never>?
    var lastScanDuration: TimeInterval = 0
    /// Processes that had menu bar items in the last full scan; `.known` scans ask only these.
    var knownItemPIDs: Set<pid_t> = []
    /// Last items per process, reused while a slow process is resting.
    var lastRawByPID: [pid_t: [RawMenuBarItem]] = [:]
    var slowOwners = SlowOwnerCooldown()
    /// Last section of each item, as measured while it was shown. With assessment mode the system
    /// hides items without moving them, so positions read while they are hidden are stale.
    var sectionMemory: [String: MenuBarSection] = [:]
    /// The same, per owning app. The system hides whole apps, and an item it hides can report
    /// different naming attributes (so a different item ID); the app is the reliable key.
    var bundleSectionMemory: [String: MenuBarSection] = [:]
    /// What is on disk, to write only when something changed.
    var persistedSections: [String: MenuBarSection] = [:]
    var imageCapturedAt: [String: Date] = [:]
    /// Tries in a row whose two shots differed while the item stayed put (see `CaptureCheck`).
    var imageChangingCount: [String: Int] = [:]
    /// Items last measured in a concealed section. While the system hides their app it also drops
    /// them from Accessibility, so they are kept here for the floating bar and the item list.
    var retainedConcealedItems: [String: MenuBarItem] = [:]
    /// The app of the item last opened from MenuTuck and how many windows it had before, so a
    /// popover or panel it opened postpones auto-hide like a menu does.
    var openedUIWatch: (pid: pid_t, windowsBefore: Int)?
    /// When the user may have rearranged the bar (a drag over it while expanded) and no scan has
    /// measured the result yet. Cleared only by a scan that started after that moment.
    var layoutChangedAt: Date?
    var refreshingBeforeCollapse = false

    // MARK: Startup (see AppController+Startup)

    var startupTask: Task<Void, Never>?
    var isStartupSettled = false
    /// One line per startup scan and its decision (bounded).
    var startupLog: [String] = []
    /// Test hook (`--simulate-late-items=N`): the first N full scans miss every other app, as if
    /// those apps had not added their items yet.
    var simulatedLateScans = 0
    /// Test hook (`--simulate-missing-app=<bundle ID>`): scans never see this app during startup.
    var simulatedMissingApp: String?
    /// Test hook (`--simulate-notch`): startup scans miss the always-hidden divider and everything
    /// left of it, as on a notched display without room for them.
    var simulatedNotch = false

    // MARK: Moves (see AppController+Actions)

    /// One move at a time: each replays a ⌘-drag in the menu bar, and two at once would collide.
    var moveQueue = MoveQueue<String>()
    var queuedMoveItems: [String: MenuBarItem] = [:]
    var isProcessingMoves = false
    /// "queued/start/end/refused" lines with times (bounded), for tests and diagnosis.
    var moveLog: [String] = []
    /// Test hook: skip the drag itself, so the check afterwards sees the item where it was.
    var skipDragForTests = false

    // Clock clicks while hiding (see AppController+NotificationCenter).
    var isReplayingClockClick = false
    /// MenuTuck's own replayed click must not start another replay.
    var ignoreClockClicksUntil = Date.distantPast
    var clockLog: [String] = []
    let clockInterceptor = ClockClickInterceptor()
    let menuBarCover = MenuBarCover()
    /// Set by `start()`; diagnostic modes that never start leave the event tap off.
    var isRunningNormally = false
    /// Test hook (`--notification-center-test --raw`): leave clock clicks to the system.
    var clockBridgeDisabledForTests = false
    /// A clock click that came in while another was being handled.
    var pendingClockClick: CGPoint?
    var clockBridgeGeneration = 0
    /// Until then, Notification Center is going away after a click let through to close it.
    var notificationCenterClosingUntil = Date.distantPast
    /// Pictures of the bars taken while the pointer rests near the clock, ready for the cover.
    var coverPrecapture: CoverPrecapture?
    var isPrecapturingCover = false

    // MARK: System hooks

    var observers: [NSObjectProtocol] = []
    var runningAppsObservation: NSKeyValueObservation?
    var permissionTimer: Timer?
    var mouseMonitors: [Any] = []

    init(diagnoseOnly: Bool = false) {
        model = AppModel(settings: settingsStore.load())
        isDiagnosticRun = diagnoseOnly
        super.init()
        loadPersistedSections()
    }

    // MARK: Lifecycle

    func start() {
        controls.onPrimaryClick = { [weak self] showAll in self?.handlePrimaryClick(showAll: showAll) }
        controls.menuBuilder = { [weak self] in self?.buildMenu() ?? NSMenu() }

        autoHide.delay = { [weak self] in
            guard let self, !self.suspendAutoHideForTests else { return 0 }
            return self.model.settings.autoHideDelay
        }
        // Only using the floating bar postpones hiding; an open settings window does not (it used to,
        // which made auto-hide look broken while settings were open).
        autoHide.isInteractingWithMenuTuck = { [weak self] in self?.floatingBar.isVisible ?? false }
        autoHide.isPointerOverRevealedItems = { [weak self] in self?.isPointerOverRevealedItems() ?? false }
        autoHide.isMenuOpen = { [weak self] in WindowList.isMenuOpen() || (self?.isActivatedItemUIOpen() ?? false) }
        autoHide.onHide = { [weak self] in self?.setState(.collapsed, source: "autoHide") }

        model.hidingBackend = hiding.kind
        hiding.onError = { [weak self] message in self?.model.statusMessage = message }

        clickTrigger.isEnabled = { [weak self] in
            guard let self else { return false }
            return self.model.settings.emptyMenuBarClickToggles && self.model.hasAccessibility
        }
        clickTrigger.onEmptyClick = { [weak self] in
            guard let self else { return }
            guard self.debouncer.allows(at: Date()) else {
                Log.app.notice("empty click ignored (debounce)")
                return
            }
            self.setState(self.model.barState.toggled, source: "emptyClick")
        }
        clickTrigger.onClockClick = { [weak self] point in
            // Only when the interceptor is not running (it takes these clicks first otherwise).
            guard let self, !self.clockInterceptor.isRunning else { return }
            self.passClockClickThrough(at: point)
        }
        clickTrigger.start()
        isRunningNormally = true
        startClockInterceptor()
        watchClockHover()
        watchForRearrangement()

        Log.app.notice("Team ID: \(SigningInfo.teamIdentifier ?? "none", privacy: .public) · backend: \(self.hiding.kind.rawValue, privacy: .public) · in /Applications: \(AppLocation.isInApplicationsFolder)")

        // Start with everything visible so nothing disappears before the layout is checked.
        setState(.expandedAll, restartAutoHide: false)
        registerHotKeys()
        observeSystem()
        startPermissionPolling()

        // Collapse only once a scan found the control items and the same layout twice in a row.
        // The first scan after launch is often incomplete (apps still adding items at login).
        beginStartupSettling()
        if !model.hasAccessibility { openSettings(tab: .permissions) }
    }

    func stop() {
        startupTask?.cancel()
        pendingRescan?.cancel()
        hiding.stop()
        clickTrigger.stop()
        clockInterceptor.stop()
        menuBarCover.close()
        mouseMonitors.forEach(NSEvent.removeMonitor)
        mouseMonitors.removeAll()
        hotKeys.unregisterAll()
        permissionTimer?.invalidate()
        permissionTimer = nil
        autoHide.cancel()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
        runningAppsObservation = nil
    }

    // MARK: State

    /// Only the divider-length backend can hide the toggle by accident (when a divider sits right of
    /// it). With assessment mode MenuTuck's own items are always allowed.
    var collapseIsBlocked: Bool {
        hiding.kind == .dividerLength && model.layoutIssues.contains(where: \.blocksCollapse)
    }

    /// Item positions mean something only while dividers are drawn where they really are.
    var positionsAreTrustworthy: Bool {
        hiding.kind == .dividerLength || model.barState != .collapsed
    }

    func hidingContext() -> HidingContext {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var entries = model.items.map {
            VisibilityPlan.Entry(ownerBundleID: $0.key.ownerBundleID, identifier: $0.key.identifier, section: $0.section)
        }
        // An app the system is hiding can drop out of Accessibility scans entirely. Without an entry
        // it would count as "running, never placed" and be allowed — briefly revealing it. Keep every
        // running app remembered in a concealed section in the plan.
        let scanned = Set(model.items.compactMap(\.key.ownerBundleID))
        for (bundle, section) in bundleSectionMemory
        where section != .visible && running.contains(bundle) && !scanned.contains(bundle) {
            entries.append(VisibilityPlan.Entry(ownerBundleID: bundle, identifier: nil, section: section))
        }
        return HidingContext(entries: entries, runningBundleIDs: running,
                             alwaysHiddenEnabled: model.settings.alwaysHiddenSectionEnabled)
    }

    func applyHiding() {
        hiding.apply(model.barState, context: hidingContext())
        model.visibilityPlan = hiding.plan
    }

    func setState(_ state: BarState, restartAutoHide: Bool = true, source: String = "internal", refreshed: Bool = false) {
        if source != "internal", source != "startup" { cancelStartupSettling(because: source) }
        // Collapsing right after a ⌘-drag: measure the new layout first, or the item just moved
        // into a hidden section would stay visible until the next expand/collapse. One quick scan,
        // then collapse whatever it found.
        if state == .collapsed, model.barState != .collapsed, hiding.kind == .assessmentMode,
           layoutChangedAt != nil, !refreshed, !refreshingBeforeCollapse
        {
            refreshingBeforeCollapse = true
            pendingRescan?.cancel()  // the scan scheduled by the drag would only race this one
            Log.app.notice("collapse deferred: layout changed, rescanning first")
            Task {
                await self.rescan(captureImages: false, scope: .known)
                self.refreshingBeforeCollapse = false
                self.setState(state, restartAutoHide: restartAutoHide, source: "\(source)+refresh", refreshed: true)
            }
            return
        }
        if state == .collapsed, collapseIsBlocked, let blocking = model.layoutIssues.first(where: \.blocksCollapse) {
            model.statusMessage = blocking.message
            NSSound.beep()
            return
        }
        if state != model.barState || source != "internal" {
            transitions.append(Transition(at: Date(), from: model.barState, to: state, source: source))
            if transitions.count > 200 { transitions.removeFirst(transitions.count - 200) }
            Log.app.notice("state \(self.model.barState.rawValue, privacy: .public) → \(state.rawValue, privacy: .public) (\(source, privacy: .public))")
        }
        model.barState = state
        debouncer.recordChange(at: Date())
        applyHiding()
        if state == .collapsed {
            autoHide.cancel()
        } else {
            if restartAutoHide { autoHide.restart() }
            // Measure the revealed layout (and photograph items that need it) once it has settled.
            scheduleRescan(after: .milliseconds(450), scope: .known)
        }
    }

    func handlePrimaryClick(showAll: Bool, source: String = "toggle") {
        if showAll {
            setState(model.barState == .expandedAll ? .collapsed : .expandedAll, source: "\(source)⌥")
        } else if model.settings.toggleOpensFloatingBar {
            toggleFloatingBar()
        } else {
            setState(model.barState.toggled, source: source)
        }
    }

    /// The strip of menu bar holding the revealed items and MenuTuck's own items, padded a little.
    func isPointerOverRevealedItems() -> Bool {
        guard let pointer = CGEvent(source: nil)?.location else { return false }
        let frames = model.items.filter { $0.section != .visible }.map(\.frame)
            + [model.controlFrames.toggle, model.controlFrames.hiddenDivider, model.controlFrames.alwaysHiddenDivider].compactMap { $0 }
        // Ignore wide hiding dividers (divider-length backend) and anything off screen.
        let usable = frames.filter { $0.width < 200 }
        guard let first = usable.first else { return false }
        let strip = usable.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -10, dy: -4)
        return strip.contains(pointer)
    }

    // MARK: Permissions & system events

    /// The login-item status asks ServiceManagement over IPC, so it is only refreshed when it can
    /// have changed (settings open, permission polling), not on every scan.
    func refreshPermissions(includeLoginItem: Bool = false) {
        let hadAccessibility = model.hasAccessibility
        model.hasAccessibility = Permissions.hasAccessibility
        model.hasScreenRecording = Permissions.hasScreenRecording
        if includeLoginItem { model.launchAtLogin = LoginItem.isEnabled }
        if !hadAccessibility, model.hasAccessibility { scheduleRescan(after: .milliseconds(200), scope: .full) }
        if model.hasAccessibility, isRunningNormally, !clockInterceptor.isRunning { startClockInterceptor() }
    }

    private func startPermissionPolling() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let settingsOpen = self.settingsWindow.isVisible
                if !self.model.hasAccessibility || !self.model.hasScreenRecording || settingsOpen {
                    self.refreshPermissions(includeLoginItem: settingsOpen)
                }
            }
        }
    }

    private func observeSystem() {
        // Launches and quits come from the running-app list itself: the workspace's launch and
        // terminate notifications leave out menu-bar-only (LSUIElement) apps, which are most of the
        // apps that put items in the menu bar.
        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.old, .new]) { [weak self] _, change in
            // Background-only apps cannot show menu bar items (see ScanScope).
            let launched = (change.newValue ?? []).filter { $0.activationPolicy != .prohibited }.map(\.bundleIdentifier)
            let quit = (change.oldValue ?? []).filter { $0.activationPolicy != .prohibited }.count
            guard !launched.isEmpty || quit > 0 else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.runningAppsChanged(launched: launched) }
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRescan(after: .seconds(1), scope: .full) }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRescan(after: .seconds(1), scope: .full) }
        })
    }

    /// While the system hides apps, one it has not been told to allow stays hidden. A newly launched
    /// app (or a new process of a relaunched one) is told about at once instead of after the scan.
    private func runningAppsChanged(launched: [String?]) {
        if !launched.isEmpty, let assessment = hiding as? AssessmentModeHiding, assessment.isConcealing,
           model.barState != .expandedAll
        {
            // A new bundle ID changes the plan by itself. Asking again with an unchanged plan re-lays
            // out the bar, so only for an app known to have items (a relaunch), not for every helper.
            let owners = Set(model.items.compactMap(\.key.ownerBundleID)).union(bundleSectionMemory.keys)
            let relaunched = launched.compactMap { $0 }.filter(owners.contains)
            if !relaunched.isEmpty {
                Log.app.notice("app relaunched \(relaunched, privacy: .public): asking the system again")
                assessment.requestAgainOnNextApply()
            }
            applyHiding()
        }
        scheduleRescan(after: .seconds(1), scope: .full)
    }

    /// `--legacy-collapse` turns rearrangement tracking off, to reproduce the old bug in tests.
    private var legacyCollapse: Bool { CommandLine.arguments.contains("--legacy-collapse") }

    /// ⌘-dragging items happens in the menu bar itself, so MenuTuck learns about it only by
    /// rescanning. A drag (pointer moved between press and release) over the bar while it is
    /// expanded marks the layout as possibly changed and schedules a quick scan. Plain clicks, such
    /// as clicking the toggle to collapse, do not.
    private func watchForRearrangement() {
        guard !legacyCollapse else { return }
        var pressedAt: CGPoint?
        let handler: (NSEvent.EventType) -> Void = { [weak self] type in
            guard let self else { return }
            let location = NSEvent.mouseLocation
            if type == .leftMouseDown {
                pressedAt = ScreenGeometry.isMouseInMenuBar() ? location : nil
                return
            }
            defer { pressedAt = nil }
            guard self.model.barState != .collapsed, let start = pressedAt,
                  hypot(location.x - start.x, location.y - start.y) > 4
            else { return }
            self.layoutChangedAt = Date()
            self.scheduleRescan(after: .milliseconds(350), scope: .known)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { event in
            let type = event.type
            MainActor.assumeIsolated { handler(type) }
        }) { mouseMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { event in
            let type = event.type
            MainActor.assumeIsolated { handler(type) }
            return event
        }) { mouseMonitors.append(local) }
    }

    // MARK: Test accessors

    var hidingBackendKind: HidingBackendKind { hiding.kind }
    var assessmentActivationCount: Int { (hiding as? AssessmentModeHiding)?.activationCount ?? 0 }
    var hidingBackendForTests: HidingBackend { hiding }
}
