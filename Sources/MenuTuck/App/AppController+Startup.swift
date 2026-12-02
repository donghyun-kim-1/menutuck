import AppKit
import MenuTuckCore

/// After launch: stay expanded and rescan until the layout is complete and stable, then collapse.
/// See `StartupReadiness` for the rules.
extension AppController {
    func beginStartupSettling() {
        startupTask?.cancel()
        startupTask = Task { [weak self] in await self?.settleAfterLaunch() }
    }

    /// Someone else (the user, a test, auto-hide) changed the state: the startup sequence must not
    /// override it.
    func cancelStartupSettling(because source: String) {
        guard let task = startupTask, !isStartupSettled else { return }
        task.cancel()
        isStartupSettled = true
        noteStartup("취소: 상태 변경(\(source))")
    }

    /// For test modes: waits until the startup sequence has collapsed (or given up).
    func waitForStartup(timeout: TimeInterval = StartupReadiness.deadline + 10) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !isStartupSettled, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(500))  // let the collapse reach the menu bar
    }

    private func settleAfterLaunch() async {
        var began = Date()
        var previous: StartupReadiness.Snapshot?
        var attempt = 0
        while !Task.isCancelled {
            guard model.hasAccessibility else {
                // Nothing can be measured yet; wait for the permission without using up the time.
                refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
                began = Date()
                continue
            }
            attempt += 1
            await rescan(scope: .full)
            guard !Task.isCancelled else { return }

            let current = currentStartupSnapshot()
            let elapsed = Date().timeIntervalSince(began)
            let decision = StartupReadiness.decide(current: current, previous: previous, attempt: attempt, elapsed: elapsed)
            noteStartup(String(format: "#%d %.1fs 구분자=%@ 문제=%@ 앱·영역=%d 숨김앱=%d → %@",
                               attempt, elapsed, current.controlsLocated ? (current.alwaysHiddenDividerMissing ? "찾음(‖ 안 보임)" : "찾음") : "없음",
                               current.blockingIssue ? "있음" : "없음", current.placements.count,
                               concealedOwnerCount(), "\(decision)"))
            switch decision {
            case .collapse, .collapseBestEffort:
                isStartupSettled = true
                setState(.collapsed, source: "startup")
                return
            case .stayExpanded:
                isStartupSettled = true
                model.statusMessage = "메뉴 막대 구분자 위치를 확인하지 못해 펼친 상태로 두었습니다. 설정에서 위치를 초기화해 보세요."
                return
            case .retry(let delay):
                previous = current
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func currentStartupSnapshot() -> StartupReadiness.Snapshot {
        StartupReadiness.Snapshot(
            controls: model.controlFrames, issues: model.layoutIssues,
            alwaysHiddenEnabled: model.settings.alwaysHiddenSectionEnabled,
            items: model.items.map { (owner: $0.key.ownerBundleID ?? $0.key.ownerName, section: $0.section) }
        )
    }

    private func concealedOwnerCount() -> Int {
        Set(model.items.filter { $0.section != .visible }.map { $0.key.ownerBundleID ?? $0.key.ownerName }).count
    }

    func noteStartup(_ line: String) {
        startupLog.append(line)
        if startupLog.count > 50 { startupLog.removeFirst(startupLog.count - 50) }
        Log.app.notice("startup \(line, privacy: .public)")
    }

    // MARK: Remembered sections across launches

    func loadPersistedSections() {
        let stored = sectionMemoryStore.load()
        persistedSections = stored
        bundleSectionMemory.merge(stored) { current, _ in current }
    }

    /// Writes the per-app sections when they changed (rarely: only after a rearrangement).
    func persistSectionsIfChanged() {
        guard bundleSectionMemory != persistedSections else { return }
        sectionMemoryStore.save(bundleSectionMemory)
        persistedSections = bundleSectionMemory
    }
}
