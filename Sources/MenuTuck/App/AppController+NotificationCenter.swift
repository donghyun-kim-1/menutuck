import AppKit
import MenuTuckCore

/// While macOS 27 hides apps for MenuTuck (assessment mode), the system swallows a click on the
/// clock, so Notification Center does not open or close. Measured on macOS 27.2 with
/// `--notification-center-test`: the click works once the request is withdrawn, and asking again
/// afterwards leaves an open Notification Center open.
///
/// So MenuTuck takes clicks on the clock and on the corner right of it (`ClockClickInterceptor`),
/// lays a still picture of the bar over it (`MenuBarCover`) so the hidden items do not flash,
/// withdraws the request, presses the clock without moving the pointer (`ClockPress`), checks that
/// Notification Center changed (trying the next way if not), then asks again.
extension AppController {
    /// How long the system needs after the request is withdrawn before a clock click goes through.
    static var clockReplayDelay: Duration = {
        let prefix = "--clock-delay="  // tests
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix(prefix) }), let ms = Int(arg.dropFirst(prefix.count)) {
            return .milliseconds(ms)
        }
        return .milliseconds(120)
    }()
    /// Notification Center must show the new state this long, unbroken, to count (its window list
    /// flickers while it animates), and hiding is asked again only after that: asked while it is
    /// still animating open, the system sometimes closes it again (measured on macOS 27.2).
    static var notificationCenterSettle: TimeInterval = {
        let prefix = "--clock-settle="  // tests
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix(prefix) }), let ms = Double(arg.dropFirst(prefix.count)) {
            return ms / 1000
        }
        return 0.4
    }()
    /// How long Notification Center may take to appear or go after the click.
    static let notificationCenterResponseTime: TimeInterval = 0.9
    /// The bar redraws this long after hiding is requested again; the cover stays until then.
    static let coverHoldAfterRestore: Duration = .milliseconds(600)
    /// Without the interceptor: how long to wait for the system to act on the user's own click.
    static let clockClickGrace: Duration = .milliseconds(250)

    func startClockInterceptor() {
        clockInterceptor.shouldIntercept = { [weak self] point in
            self?.isClockClickToBridge(point) ?? false
        }
        clockInterceptor.onClick = { [weak self] point in
            self?.bridgeClockClick(at: point)
        }
        if !clockInterceptor.start() {
            Log.app.notice("clock interceptor unavailable; using the passive click monitor")
        }
    }

    /// The clock's zone from the latest scan.
    var clockZone: ClockZone? {
        guard let clock = model.items.first(where: { SystemMenuExtra.isClock(identifier: $0.key.identifier) })
        else { return nil }
        let centre = CGPoint(x: clock.frame.midX, y: clock.frame.midY)
        guard let screen = Self.menuBarScreens().first(where: { $0.frame.contains(centre) }) else { return nil }
        return ClockZone(clock: clock.frame, screen: screen.frame)
    }

    /// Screens in global top-left coordinates, with their menu bar heights.
    static func menuBarScreens() -> [(frame: CGRect, barHeight: CGFloat)] {
        NSScreen.screens.map { (ScreenGeometry.topLeftRect(fromAppKit: $0.frame), ScreenGeometry.menuBarHeight(of: $0)) }
    }

    /// Where on the clicked display's menu bar to click the clock, if `point` is in its zone.
    func clockTarget(for point: CGPoint) -> CGPoint? {
        guard let zone = clockZone,
              let screen = Self.menuBarScreens().first(where: { zone.contains(point, screens: [$0.frame], menuBarHeight: $0.barHeight) })
        else { return nil }
        return zone.clockCentre(near: point, screens: [screen.frame], menuBarHeight: screen.barHeight)
    }

    /// Called from the event tap for every left mouse-down: keep it short. While a click is being
    /// passed on, another one in the zone is taken too (and dropped), or it would undo the first.
    private func isClockClickToBridge(_ point: CGPoint) -> Bool {
        guard model.settings.clockOpensNotificationCenter, !clockBridgeDisabledForTests, model.hasAccessibility,
              let assessment = hiding as? AssessmentModeHiding, assessment.isConcealing || isReplayingClockClick,
              clockTarget(for: point) != nil
        else { return false }
        if isReplayingClockClick || WindowList.notificationCenterPanelCount() == 0 { return true }
        // Still on screen, but going away after the click let through below: the system would
        // swallow this one (hiding is on), so take it and open Notification Center again.
        if Date() < notificationCenterClosingUntil { return true }
        // An open Notification Center covers the whole screen, menu bar included, and closes on a
        // click outside its panel. That click reaches it even while hiding: let it through.
        notificationCenterClosingUntil = Date().addingTimeInterval(Self.notificationCenterCloseTime)
        clockLog.append("pass-through close")
        Log.app.notice("notification center open: click passed through to close it")
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.followPassedThroughClose(at: point) }
        }
        return false
    }

    /// Now and then (measured on macOS 27.2, about one in ten) the system ignores the click let
    /// through while hiding, or closes Notification Center and opens it again right away. Then
    /// MenuTuck closes it the way it opens it. Stops as soon as the user clicks again or another
    /// clock click is being handled.
    private func followPassedThroughClose(at point: CGPoint) {
        let passedAt = Date()
        let generation = clockBridgeGeneration
        Task { @MainActor in
            let interrupted = {
                self.clockBridgeGeneration != generation || self.isReplayingClockClick
                    || (self.clockInterceptor.lastUserMouseDownAt ?? .distantPast) > passedAt
            }
            var closedAt: Date?
            while closedAt == nil, Date().timeIntervalSince(passedAt) < Self.notificationCenterCloseTime {
                try? await Task.sleep(for: .milliseconds(30))
                if interrupted() { return }
                if WindowList.notificationCenterPanelCount() == 0 { closedAt = Date() }
            }
            guard let closedAt else {
                clockLog.append("pass-through close missed")
                Log.app.notice("notification center did not close on the click let through; closing it")
                bridgeClockClick(at: point)
                return
            }
            while Date().timeIntervalSince(closedAt) < Self.reopenWatchTime {
                try? await Task.sleep(for: .milliseconds(50))
                if interrupted() { return }
                if WindowList.notificationCenterPanelCount() > 0 {
                    clockLog.append("reopened by itself")
                    Log.app.notice("notification center opened again by itself after closing; closing it")
                    bridgeClockClick(at: point)
                    return
                }
            }
        }
    }

    /// How long after a let-through close Notification Center is watched for opening by itself.
    static let reopenWatchTime: TimeInterval = 1.2

    /// Hiding is withdrawn no sooner than this after it was last asked for.
    static let minimumGapAfterHidingRequest: TimeInterval = 0.4
    /// How long Notification Center may take to go away after a click that closes it.
    static let notificationCenterCloseTime: TimeInterval = 0.8

    // MARK: Cover pictures taken ahead

    struct CoverPrecapture {
        let at: Date
        let state: BarState
        let strips: [(frame: CGRect, image: CGImage)]
    }

    /// A picture this old or newer is used as is; taking one costs tens of milliseconds the user
    /// would otherwise wait after clicking.
    static let coverPrecaptureMaxAge: TimeInterval = 1.5
    /// How close to the clock the pointer must be for a picture to be taken ahead.
    static let coverPrecaptureMargin: CGFloat = 120

    /// Takes the cover pictures while the pointer is near the clock, before the click.
    func watchClockHover() {
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            MainActor.assumeIsolated { self?.precaptureCoverIfNearClock() }
        }
        if let monitor { mouseMonitors.append(monitor) }
    }

    private func precaptureCoverIfNearClock() {
        let now = Date()
        if let pre = coverPrecapture, now.timeIntervalSince(pre.at) < Self.coverPrecaptureMaxAge - 0.5 { return }
        guard !isPrecapturingCover, model.settings.clockOpensNotificationCenter, model.hasScreenRecording,
              let assessment = hiding as? AssessmentModeHiding, assessment.isConcealing,
              let zone = clockZone
        else { return }
        let mouse = NSEvent.mouseLocation
        let pointer = CGPoint(x: mouse.x, y: ScreenGeometry.primaryHeight - mouse.y)
        let screens = Self.menuBarScreens()
        let barHeight = screens.map(\.barHeight).max() ?? 37
        guard zone.isNear(pointer, screens: screens.map(\.frame), menuBarHeight: barHeight, margin: Self.coverPrecaptureMargin),
              !isMenuBarCovered, captureReadiness(now: now) == .ready
        else { return }
        isPrecapturingCover = true
        let state = model.barState
        Task { @MainActor in
            let started = Date()
            let strips = await capturer.captureMenuBarStrips()
            isPrecapturingCover = false
            // Only if nothing changed on the bar while the pictures were taken.
            guard !strips.isEmpty, model.barState == state, !isMenuBarCovered,
                  captureReadiness(now: Date()) == .ready
            else { return }
            coverPrecapture = CoverPrecapture(at: started, state: state, strips: strips)
        }
    }

    /// The pictures taken ahead, if the bar still looks like that.
    private func usableCoverPrecapture(now: Date) -> [(frame: CGRect, image: CGImage)]? {
        guard let pre = coverPrecapture, now.timeIntervalSince(pre.at) <= Self.coverPrecaptureMaxAge,
              pre.state == model.barState
        else { return nil }
        let changes = [debouncer.lastChange, (hiding as? AssessmentModeHiding)?.lastActivityAt].compactMap { $0 }
        guard changes.allSatisfy({ $0 < pre.at }) else { return nil }
        return pre.strips
    }

    /// Ways to press the clock once the request is withdrawn, tried in order until Notification
    /// Center changes. Measured on macOS 27.2: only a real click opens it; the Accessibility press
    /// and a click posted to MenuBarAgent alone do nothing, even 500 ms after the withdrawal.
    enum ClockPress: String, CaseIterable {
        /// A real click where the user clicked (the clock or the corner, both open Notification
        /// Center), at the pointer's current spot when it is still there: the pointer does not move.
        case clickInPlace
        /// A real click at the clock's centre; the pointer jumps there and back.
        case clockClick
        /// The clock's Accessibility press action (no effect on macOS 27.2; for tests).
        case accessibility
        /// A click posted to the process that draws the clock only (no effect on macOS 27.2).
        case processClick
    }

    /// `--clock-press=<method>` limits the methods (tests).
    static var clockPressOrder: [ClockPress] = {
        let prefix = "--clock-press="
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix(prefix) }),
           let only = ClockPress(rawValue: String(arg.dropFirst(prefix.count))) { return [only] }
        // A second click in place before the one that moves the pointer: a missed first click
        // is a matter of timing, not of the spot (measured on macOS 27.2).
        return [.clickInPlace, .clickInPlace, .clockClick]
    }()

    /// The user clicked the clock or the corner (taken by the interceptor). A click that arrives
    /// while one is being handled is remembered and handled right after, not dropped.
    func bridgeClockClick(at point: CGPoint) {
        guard let assessment = hiding as? AssessmentModeHiding, assessment.isConcealing || isReplayingClockClick,
              let clock = model.items.first(where: { SystemMenuExtra.isClock(identifier: $0.key.identifier) })
        else { return }
        if isReplayingClockClick {
            pendingClockClick = point
            return
        }
        isReplayingClockClick = true
        clockBridgeGeneration += 1
        let generation = clockBridgeGeneration
        Task { @MainActor in
            let started = Date()
            let ms = { (date: Date) in Int(date.timeIntervalSince(started) * 1000) }
            var timings: [String] = []
            // Clicked again while Notification Center is still going away: let it finish, then open.
            if Date() < notificationCenterClosingUntil, WindowList.notificationCenterPanelCount() > 0 {
                while Date() < notificationCenterClosingUntil, WindowList.notificationCenterPanelCount() > 0 {
                    try? await Task.sleep(for: .milliseconds(20))
                }
                timings.append("closed@\(ms(Date()))")
            }
            notificationCenterClosingUntil = .distantPast
            // Hiding was asked again a moment ago (the click before this one): withdrawn this soon,
            // the system misses the click that follows (measured on macOS 27.2).
            if let last = assessment.lastActivityAt {
                let wait = Self.minimumGapAfterHidingRequest - Date().timeIntervalSince(last)
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                    timings.append("gap@\(ms(Date()))")
                }
            }
            let wantOpen = WindowList.notificationCenterPanelCount() == 0
            // Every display's bar shows the hidden items for a moment, not only the clicked one (the
            // clock's own frame is on just one of them, usually the main display).
            if model.hasScreenRecording {
                if let ready = usableCoverPrecapture(now: Date()) {
                    menuBarCover.show(ready)
                    timings.append("cover(ahead)@\(ms(Date()))")
                } else {
                    menuBarCover.show(await capturer.captureMenuBarStrips())
                    timings.append("cover@\(ms(Date()))")
                }
            }
            coverPrecapture = nil  // the bar is about to change
            let clockCentre = clockTarget(for: point) ?? clock.center
            let covered = menuBarCover.isShown
            assessment.suspend()
            try? await Task.sleep(for: Self.clockReplayDelay)
            timings.append("click@\(ms(Date()))")
            var used: [String] = []
            var changed = false
            for method in Self.clockPressOrder where !changed {
                switch method {
                case .clickInPlace:
                    // Still in the zone: click right under the pointer, so it stays put.
                    let now = CGEvent(source: nil)?.location ?? point
                    let spot = clockTarget(for: now) != nil ? now : point
                    used.append(spot == now ? "in-place" : "in-place(moved)")
                    if spot == now { await EventActions.click(at: spot) } else { await EventActions.clickRestoringPointer(at: spot) }
                case .clockClick:
                    used.append("clock")
                    await EventActions.clickRestoringPointer(at: clockCentre)
                case .accessibility:
                    let status = AXUIElementPerformAction(clock.element, kAXPressAction as CFString)
                    used.append("ax(\(status.rawValue))")
                case .processClick:
                    used.append("pid")
                    await EventActions.click(at: clock.center, toPID: clock.pid)
                }
                let result = await waitForNotificationCenter(open: wantOpen, within: Self.notificationCenterResponseTime)
                changed = result.changed
                if let seen = result.firstSeen { timings.append("seen@\(ms(seen))") }
            }
            let changedAt = Date()
            hiding.apply(model.barState, context: hidingContext())
            // Diagnosis: does Notification Center flip back by itself afterwards?
            if changed {
                Task { @MainActor in
                    let expected = wantOpen
                    for _ in 0..<40 {
                        try? await Task.sleep(for: .milliseconds(50))
                        guard clockBridgeGeneration == generation else { return }  // the next click took over
                        if (WindowList.notificationCenterPanelCount() > 0) != expected {
                            let now = Date()
                            let ms = Int(now.timeIntervalSince(changedAt) * 1000)
                            // A click by the user since then explains it; none means the system did it.
                            let cause = clockInterceptor.lastUserMouseDownAt
                                .flatMap { $0 > changedAt ? "user click \(Int(now.timeIntervalSince($0) * 1000)) ms before" : nil }
                                ?? "no user click"
                            clockLog.append("bounced \(expected ? "closed" : "open") \(ms) ms after (\(cause))")
                            Log.app.notice("notification center bounced back \(ms) ms after (\(cause, privacy: .public))")
                            return
                        }
                    }
                }
            }
            // Ready for the next click now; the cover stays until the bar has redrawn.
            isReplayingClockClick = false
            let summary = String(format: "%@ %@ via %@, %.0f ms%@ [%@]", wantOpen ? "open" : "close",
                                 changed ? "done" : "FAILED", used.joined(separator: ","),
                                 Date().timeIntervalSince(started) * 1000, covered ? ", covered" : "",
                                 timings.joined(separator: " "))
            clockLog.append(summary)
            if clockLog.count > 50 { clockLog.removeFirst(clockLog.count - 50) }
            Log.app.notice("notification center \(summary, privacy: .public)")
            if let pending = pendingClockClick {
                pendingClockClick = nil
                bridgeClockClick(at: pending)  // shows its own cover
                return
            }
            try? await Task.sleep(for: Self.coverHoldAfterRestore)
            if clockBridgeGeneration == generation, !isReplayingClockClick { menuBarCover.hide() }
        }
    }

    /// Without the interceptor (no event tap): the click already went to the system. If nothing
    /// happened, pass it on the same way.
    func passClockClickThrough(at point: CGPoint) {
        guard model.settings.clockOpensNotificationCenter, !clockBridgeDisabledForTests, model.hasAccessibility,
              let assessment = hiding as? AssessmentModeHiding, assessment.isConcealing,
              !isReplayingClockClick, Date() >= ignoreClockClicksUntil
        else { return }
        let panelsBefore = WindowList.notificationCenterPanelCount()
        Task { @MainActor in
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(20)) }
            try? await Task.sleep(for: Self.clockClickGrace)
            guard WindowList.notificationCenterPanelCount() == panelsBefore else { return }
            ignoreClockClicksUntil = Date().addingTimeInterval(2)
            bridgeClockClick(at: point)
        }
    }

    /// Waits until Notification Center has shown the wanted state for `notificationCenterSettle`
    /// without a break, giving up after `seconds`.
    /// - Returns: whether it settled, and when the wanted state was (last) first seen.
    private func waitForNotificationCenter(open: Bool, within seconds: TimeInterval) async -> (changed: Bool, firstSeen: Date?) {
        let deadline = Date().addingTimeInterval(seconds + Self.notificationCenterSettle)
        var since: Date?
        repeat {
            if (WindowList.notificationCenterPanelCount() > 0) == open {
                let start = since ?? Date()
                since = start
                if Date().timeIntervalSince(start) >= Self.notificationCenterSettle { return (true, start) }
            } else {
                since = nil
                if Date() > deadline.addingTimeInterval(-Self.notificationCenterSettle) { return (false, nil) }
            }
            try? await Task.sleep(for: .milliseconds(20))
        } while Date() < deadline
        return (false, since)
    }
}
