import AppKit
import MenuTuckCore

/// Reading the menu bar: when to scan, what to ask, turning raw items into sections, and pictures.
extension AppController {
    func scheduleRescan(after delay: Duration = .milliseconds(800), scope: ScanScope = .known) {
        pendingRescan?.cancel()
        pendingRescan = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.rescan(scope: scope)
        }
    }

    /// - Parameters:
    ///   - captureImages: photograph shown items whose picture is missing or old.
    ///   - scope: `.full` asks every app that can show items; `.known` only those that had items
    ///     last time (enough after expanding, collapsing or dragging).
    func rescan(captureImages: Bool = true, scope: ScanScope = .full) async {
        refreshPermissions()
        guard model.hasAccessibility else {
            model.items = []
            model.layoutIssues = [.controlItemsNotLocated]
            return
        }
        scanGeneration += 1
        let generation = scanGeneration
        model.isScanning = true
        defer { if generation == scanGeneration { model.isScanning = false } }

        let startedAt = Date()
        let myPID = ProcessInfo.processInfo.processIdentifier
        let running = RunningAppSnapshot.current()
        let runningPIDs = Set(running.map(\.pid))
        slowOwners.retain(only: runningPIDs)

        var toScan: [RunningAppSnapshot] = []
        var reused: [RawMenuBarItem] = []
        for app in running
        where scope.includes(pid: app.pid, isBackgroundOnly: app.isBackgroundOnly, knownItemPIDs: knownItemPIDs, ownPID: myPID) {
            if app.pid != myPID, slowOwners.isCoolingDown(pid: app.pid, at: startedAt) {
                reused += lastRawByPID[app.pid] ?? []  // resting: use what it answered last time
            } else {
                toScan.append(app)
            }
        }

        let result = await scanner.scan(apps: toScan)
        guard generation == scanGeneration else { return }  // a newer scan superseded this one

        let finishedAt = Date()
        for (pid, duration) in result.durations where pid != myPID {
            slowOwners.record(pid: pid, duration: duration, at: finishedAt)
        }
        for app in toScan { lastRawByPID[app.pid] = nil }
        for item in result.items { lastRawByPID[item.app.pid, default: []].append(item) }
        lastRawByPID = lastRawByPID.filter { runningPIDs.contains($0.key) }

        var raw = result.items + reused
        if !isStartupSettled { raw = applyStartupSimulation(raw, scope: scope) }
        if scope == .full {
            knownItemPIDs = Set(raw.map(\.app.pid))
        } else {
            knownItemPIDs.formUnion(raw.map(\.app.pid))
        }

        let measured = positionsAreTrustworthy
        apply(raw, pruneStaleImages: scope == .full)
        lastScanDuration = finishedAt.timeIntervalSince(startedAt)
        if measured, let changed = layoutChangedAt, startedAt > changed { layoutChangedAt = nil }
        model.lastScan = finishedAt
        Log.scan.debug("Scan \(String(describing: scope), privacy: .public): \(toScan.count) apps, \(raw.count) items, \(Int(self.lastScanDuration * 1000)) ms, resting \(self.slowOwners.coolingDownCount)")

        if captureImages, model.settings.captureItemImages, model.hasScreenRecording {
            await captureVisibleItemImages()
        }
    }

    func rememberedSection(id: String, bundle: String?) -> MenuBarSection? {
        sectionMemory[id] ?? bundle.flatMap { bundleSectionMemory[$0] }
    }

    func apply(_ raw: [RawMenuBarItem], pruneStaleImages: Bool = false) {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let isOwn: (RawMenuBarItem) -> Bool = {
            $0.app.pid == myPID || ControlItemRole(identifier: $0.identifier) != nil
        }
        let frames = ControlItemRole.classify(raw.filter(isOwn).map { ($0.identifier, $0.frame) })
        let layout = ControlItemLayout(frames: frames)
        let trustworthy = positionsAreTrustworthy
        // Without the hidden divider every item would measure as shown; such a scan must not
        // overwrite what is known (on a notched display the divider can drop off the bar).
        let canMeasure = frames.canMeasureSections
        model.controlFrames = frames
        if trustworthy {
            model.layoutIssues = layout.validate(alwaysHiddenEnabled: model.settings.alwaysHiddenSectionEnabled)
        }

        // Ordinals are per owner, left to right.
        let others = raw.filter { !isOwn($0) }.sorted { $0.frame.minX < $1.frame.minX }
        var ordinals: [pid_t: Int] = [:]
        let labels = others.map { MenuBarItemKey.label(title: $0.title, description: $0.axDescription, help: $0.help) }
        let keys = zip(others, labels).map { item, label -> MenuBarItemKey in
            let ordinal = ordinals[item.app.pid, default: 0]
            ordinals[item.app.pid] = ordinal + 1
            return MenuBarItemKey(ownerBundleID: item.app.bundleID, ownerName: item.app.name,
                                  identifier: item.identifier, label: label, ordinal: ordinal)
        }
        let ids = MenuBarItemKey.uniqueStableIDs(keys)
        model.items = others.indices.map { index in
            let item = others[index], key = keys[index], id = ids[index]
            let remembered = rememberedSection(id: id, bundle: key.ownerBundleID)
            // While the always-hidden divider is not on screen (notch), remembered always-hidden
            // items stay there instead of being measured as merely hidden.
            let measured: MenuBarSection = !canMeasure ? (remembered ?? .visible)
                : layout.section(ofItemFrame: item.frame, remembered: remembered,
                                 alwaysHiddenEnabled: model.settings.alwaysHiddenSectionEnabled)
            // Expanded (not "show all") with assessment mode: always-hidden items are still hidden by
            // the system, so their Accessibility frames are stale. Measuring them would move them to
            // another section and briefly reveal them. Keep what was measured while they were shown.
            let staleWhileExpanded = hiding.kind == .assessmentMode && model.barState == .expanded
                && remembered == .alwaysHidden
            return MenuBarItem(
                id: id, key: key, element: item.element, pid: item.app.pid, frame: item.frame,
                // Display uses the raw label (live values included); identity uses the normalised one.
                displayName: DisplayNameResolver.displayName(identifier: key.identifier, label: labels[index], ownerName: key.ownerName),
                section: trustworthy && canMeasure && !staleWhileExpanded ? measured : (remembered ?? measured)
            )
        }
        if trustworthy, canMeasure { rememberSections() }
        includeRetainedConcealedItems(measuredNow: trustworthy && canMeasure)
        // Apps launched or quit while collapsed change what the system must hide.
        if hiding.kind == .assessmentMode, model.barState != .expandedAll { applyHiding() }

        let currentIDs = Set(model.items.map(\.id))
        if pruneStaleImages {
            // Only pictures of items that still exist stay in memory (the disk cache keeps the rest).
            model.images = model.images.filter { currentIDs.contains($0.key) }
            imageCapturedAt = imageCapturedAt.filter { currentIDs.contains($0.key) }
            imageChangingCount = imageChangingCount.filter { currentIDs.contains($0.key) }
        }
        for item in model.items where model.images[item.id] == nil {
            if let cached = imageCache.image(for: item.id) { model.images[item.id] = cached }
        }
    }

    /// Keeps concealed items listed while the system hides them (they vanish from Accessibility).
    private func includeRetainedConcealedItems(measuredNow: Bool) {
        let present = Set(model.items.map(\.id))
        let runningPIDs = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        let revealed = model.barState.revealedSections
        if measuredNow {
            for item in model.items where item.section != .visible { retainedConcealedItems[item.id] = item }
            for item in model.items where item.section == .visible { retainedConcealedItems[item.id] = nil }
        }
        retainedConcealedItems = retainedConcealedItems.filter { id, item in
            guard runningPIDs.contains(item.pid) else { return false }  // app quit
            // Its section is on screen but the item is not there: it really is gone.
            if revealed.contains(item.section), !present.contains(id), measuredNow { return false }
            return true
        }
        let missing = retainedConcealedItems.values.filter { !present.contains($0.id) && !revealed.contains($0.section) }
        if !missing.isEmpty {
            model.items = (model.items + missing).sorted { $0.frame.minX < $1.frame.minX }
        }
    }

    private func rememberSections() {
        for item in model.items { sectionMemory[item.id] = item.section }
        // Per app: the most concealed section any of its items is in (hiding is per app anyway).
        let rank: [MenuBarSection: Int] = [.visible: 0, .hidden: 1, .alwaysHidden: 2]
        var byBundle: [String: MenuBarSection] = [:]
        for item in model.items {
            guard let bundle = item.key.ownerBundleID else { continue }
            if let current = byBundle[bundle], rank[current]! >= rank[item.section]! { continue }
            byBundle[bundle] = item.section
        }
        // Apps not seen in this scan (hidden by the system, AX silent) keep what we knew.
        bundleSectionMemory.merge(byBundle) { _, new in new }
        persistSectionsIfChanged()
    }

    /// Test hooks that make startup scans incomplete (see `simulatedLateScans`, `simulatedMissingApp`).
    private func applyStartupSimulation(_ raw: [RawMenuBarItem], scope: ScanScope) -> [RawMenuBarItem] {
        var result = raw
        if let missing = simulatedMissingApp { result.removeAll { $0.app.bundleID == missing } }
        if simulatedNotch,
           let divider = result.first(where: { ControlItemRole(identifier: $0.identifier) == .alwaysHiddenDivider })?.frame {
            result.removeAll { ControlItemRole(identifier: $0.identifier) == .alwaysHiddenDivider || $0.frame.midX < divider.minX }
        }
        if simulatedLateScans > 0, scope == .full {
            simulatedLateScans -= 1
            let myPID = ProcessInfo.processInfo.processIdentifier
            let owners = Set(result.filter { $0.app.pid != myPID }.map(\.app.pid)).sorted()
            let late = Set(owners.enumerated().filter { $0.offset % 2 == 0 }.map(\.element))
            result.removeAll { late.contains($0.app.pid) }
        }
        return result
    }

    // MARK: Pictures

    /// Photographs shown items whose picture is missing or older than `ImageRefreshPolicy.maxAge`.
    /// Skips ScreenCaptureKit entirely when there is nothing to do, which is the common case.
    ///
    /// Only once the bar has settled (see `CaptureCheck`): not right after an expand, a collapse or
    /// a hiding request, and not while Notification Center or the clock cover is over the bar.
    func captureVisibleItemImages() async {
        let now = Date()
        let state = model.barState
        let shown = state.revealedSections
        let candidates = model.items
            .filter { shown.contains($0.section) && ImageRefreshPolicy.needsCapture(lastCapturedAt: imageCapturedAt[$0.id], now: now) }
        guard !candidates.isEmpty else { return }
        guard !isMenuBarCovered else {
            Log.capture.debug("Capture skipped: menu bar covered")
            return
        }
        if case .wait(let remaining) = captureReadiness(now: now) {
            Log.capture.debug("Capture deferred \(Int(remaining * 1000)) ms: menu bar settling")
            // Startup scans again by itself; elsewhere one more scan measures the settled layout.
            if isStartupSettled { scheduleRescan(after: .milliseconds(Int(remaining * 1000) + 50), scope: .known) }
            return
        }
        let targets = candidates.map {
            MenuBarImageCapturer.Target(id: $0.id, frame: $0.frame, element: $0.element,
                                        mayChange: imageChangingCount[$0.id, default: 0] >= CaptureCheck.acceptChangingAfter)
        }
        let outcome = await capturer.capture(targets)
        // The bar changed while the shots were taken: none of them can be trusted.
        guard model.barState == state, !isMenuBarCovered, captureReadiness(now: Date()) == .ready else {
            Log.capture.debug("Capture discarded: menu bar changed meanwhile")
            return
        }
        for (id, crop) in outcome.crops {
            model.images[id] = imageCache.store(crop, for: id)
            imageCapturedAt[id] = now
            imageChangingCount[id] = nil
        }
        for id in outcome.changing { imageChangingCount[id, default: 0] += 1 }
        if !outcome.changing.isEmpty || !outcome.rejected.isEmpty {
            Log.capture.debug("Capture kept \(outcome.crops.count), changing \(outcome.changing.count), rejected \(outcome.rejected.count)")
        }
    }

    /// Something is drawn over the menu bar: Notification Center, or the still picture shown while
    /// a clock click is passed on.
    var isMenuBarCovered: Bool {
        isReplayingClockClick || menuBarCover.isShown || WindowList.notificationCenterPanelCount() > 0
    }

    func captureReadiness(now: Date) -> CaptureCheck.Readiness {
        CaptureCheck.readiness(
            changes: [debouncer.lastChange, (hiding as? AssessmentModeHiding)?.lastActivityAt], now: now)
    }

    func clearImageCache() {
        imageCache.removeAll()
        model.images.removeAll()
        imageCapturedAt.removeAll()
        imageChangingCount.removeAll()
        Task { await rescan(scope: .known) }
    }

    func captureMenuBarStrips() async -> [CGImage] {
        await capturer.captureStrips()
    }

    func captureMenuBarStripsWithFrames() async -> [(frame: CGRect, image: CGImage)] {
        await capturer.captureStripsWithFrames()
    }
}
