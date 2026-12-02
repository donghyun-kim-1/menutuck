import AppKit
import MenuTuckCore

/// User-facing actions: items, settings, hot keys, the floating bar and the settings window.
extension AppController {
    // MARK: Floating bar

    /// - Parameter onPointerScreen: opened with the keyboard: show it on the display with the pointer
    ///   (the one being used), not necessarily the one with the toggle.
    func toggleFloatingBar(onPointerScreen: Bool = false) {
        if floatingBar.isVisible {
            floatingBar.close()
            return
        }
        let screens = NSScreen.screens
        floatingBar.show(anchor: FloatingBarPlacement.anchor(
            toggle: controls.toggleAnchor(), pointer: NSEvent.mouseLocation,
            screens: screens.map(\.frame), visibleFrames: screens.map(\.visibleFrame),
            preferPointerScreen: onPointerScreen
        ))
        Task { await rescan(captureImages: false, scope: .known) }
    }

    // MARK: Items

    /// Reveals an item if needed, then clicks it.
    func activate(_ item: MenuBarItem) async {
        floatingBar.close()
        if !model.barState.revealedSections.contains(item.section) {
            setState(BarState.revealing(item.section), restartAutoHide: false, source: "activate")
            try? await Task.sleep(for: .milliseconds(350))
            await rescan(captureImages: false, scope: .known)
        }
        guard let current = model.items.first(where: { $0.id == item.id }) else {
            model.statusMessage = "‘\(item.displayName)’ 항목을 다시 찾지 못했습니다."
            return
        }
        let pid = current.pid
        let windowsBefore = WindowList.ownerWindowCount(pid: pid)
        openedUIWatch = (pid, windowsBefore)

        // Press through Accessibility without waiting for the answer: an app showing a regular menu
        // does not answer until the menu closes, so the call times out *although it worked*. Treating
        // that as failure used to add a synthetic click, which moved the pointer to the menu bar and
        // closed the menu that had just opened (so it took several clicks).
        let element = current.element
        let press = Task.detached { () -> AXError in
            AXUIElementSetMessagingTimeout(element, 0.3)
            return AXUIElementPerformAction(element, kAXPressAction as CFString)
        }
        if await waitForOpenedUI(pid: pid, windowsBefore: windowsBefore, timeout: .milliseconds(600)) {
            Log.interaction.info("Opened \(current.id, privacy: .public) via AXPress")
        } else {
            let result = await press.value
            switch result {
            case .success, .cannotComplete:
                // Accepted (or still busy answering): the app reacted in a way we cannot see, such as
                // toggling a window it already had. Do not click on top of it.
                Log.interaction.info("AXPress \(result.rawValue) for \(current.id, privacy: .public), nothing visible opened")
            default:
                // The item really does not take AXPress: click it, then put the pointer straight back.
                Log.interaction.info("AXPress unsupported (\(result.rawValue)) for \(current.id, privacy: .public); clicking")
                await EventActions.clickRestoringPointer(at: current.center)
            }
        }
        if model.barState != .collapsed { autoHide.restart() }
    }

    /// Whether a menu, popover or panel appeared (a pop-up-menu-level window, or a new window of
    /// the item's app) within `timeout`.
    private func waitForOpenedUI(pid: pid_t, windowsBefore: Int, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(60))
            if WindowList.isMenuOpen() || WindowList.ownerWindowCount(pid: pid) > windowsBefore { return true }
        }
        return false
    }

    /// True while the item last opened from MenuTuck still shows something (menu, popover, panel).
    func isActivatedItemUIOpen() -> Bool {
        guard let watch = openedUIWatch else { return false }
        if WindowList.ownerWindowCount(pid: watch.pid) > watch.windowsBefore { return true }
        openedUIWatch = nil
        return false
    }

    /// Asks for an item to move into another section. Requests run one at a time in order; an
    /// item already waiting or moving, the section it is in, or a section that is turned off are
    /// refused at once with a message.
    func requestMove(_ item: MenuBarItem, to target: MenuBarSection, source: String = "menu") {
        if let refusal = MoveCheck.refusal(
            current: model.items.first(where: { $0.id == item.id })?.section ?? item.section, target: target,
            alwaysHiddenEnabled: model.settings.alwaysHiddenSectionEnabled,
            hasAccessibility: model.hasAccessibility, alreadyMoving: moveQueue.contains(item.id)
        ) {
            let kind: MoveOutcome.Kind = if case .sameSection = refusal { .info } else { .failure }
            report(item.id, MoveOutcome(kind: kind, message: refusal.message))
            noteMove("refused \(item.id) → \(target.rawValue) (\(source)): \(refusal)")
            return
        }
        _ = moveQueue.enqueue(item.id, to: target)
        queuedMoveItems[item.id] = item
        model.moveStates[item.id] = .queued
        noteMove("queued \(item.id) → \(target.rawValue) (\(source))")
        processMoves()
    }

    private func processMoves() {
        guard !isProcessingMoves else { return }
        isProcessingMoves = true
        Task {
            while let request = moveQueue.next() {
                if let item = queuedMoveItems.removeValue(forKey: request.item) {
                    model.moveStates[item.id] = .moving
                    noteMove("start \(item.id) → \(request.target.rawValue)")
                    await move(item, to: request.target)
                    noteMove("end \(item.id)")
                    model.moveStates[item.id] = nil
                }
                moveQueue.finish()
            }
            isProcessingMoves = false
        }
    }

    private func report(_ itemID: String, _ outcome: MoveOutcome) {
        model.moveFeedback = MoveFeedback(itemID: itemID, outcome: outcome, at: Date())
        Log.interaction.notice("move \(itemID, privacy: .public): \(outcome.message, privacy: .public)")
    }

    func noteMove(_ line: String) {
        moveLog.append(String(format: "%.2f ", Date().timeIntervalSinceReferenceDate) + line)
        if moveLog.count > 100 { moveLog.removeFirst(moveLog.count - 100) }
    }

    /// Moves an item into another section by replaying a ⌘-drag across the divider, then checks
    /// with a rescan where it landed. Use `requestMove`, which keeps moves from overlapping.
    func move(_ item: MenuBarItem, to target: MenuBarSection) async {
        guard model.hasAccessibility else { return report(item.id, MoveOutcome(kind: .failure, message: MoveCheck.Refusal.noAccessibility.message)) }
        if target == .alwaysHidden, !model.settings.alwaysHiddenSectionEnabled {
            return report(item.id, MoveOutcome(kind: .failure, message: MoveCheck.Refusal.sectionDisabled(target).message))
        }
        let previous = model.barState
        floatingBar.close()
        setState(.expandedAll, restartAutoHide: false, source: "move")
        try? await Task.sleep(for: .milliseconds(450))
        await rescan(captureImages: false, scope: .known)

        guard let current = model.items.first(where: { $0.id == item.id }) else {
            report(item.id, MoveOutcome(kind: .failure,
                                        message: "‘\(item.displayName)’ 항목을 찾지 못했습니다. 앱이 종료됐거나 항목이 사라졌을 수 있습니다."))
            setState(previous, source: "move")
            return
        }
        do {
            let plan = try DragPlan.make(itemFrame: current.frame, from: current.section, to: target,
                                         controls: model.controlFrames)
            if !skipDragForTests { await EventActions.drag(plan) }
            try? await Task.sleep(for: .milliseconds(400))
            await rescan(scope: .known)
            let moved = model.items.first(where: { $0.id == item.id })
            let split = hiding.kind == .assessmentMode ? splitApps().first { $0.bundleID == moved?.key.ownerBundleID } : nil
            report(item.id, MoveOutcome.after(name: item.displayName, target: target, landed: moved?.section,
                                               splitApp: split?.appName))
        } catch .alreadyInSection {
            report(item.id, MoveOutcome(kind: .info, message: MoveCheck.Refusal.sameSection(target).message))
        } catch {
            report(item.id, MoveOutcome(kind: .failure, message: Self.describe(error)))
        }
        setState(previous, source: "move")
    }

    /// Apps whose items are in different sections (matters for macOS 27's app-level hiding).
    func splitApps() -> [SplitApps.Split] {
        SplitApps.find(model.items.map {
            SplitApps.Item(ownerBundleID: $0.key.ownerBundleID, identifier: $0.key.identifier,
                           appName: $0.ownerName, section: $0.section)
        })
    }

    private static func describe(_ failure: DragPlan.Failure) -> String {
        switch failure {
        case .alreadyInSection: "이미 그 영역에 있습니다."
        case .missingDivider(let section): "\(section.displayName) 구분자 위치를 찾지 못했습니다."
        case .dividersNotRevealed: "구분자가 아직 펼쳐지지 않았습니다. 잠시 후 다시 시도해 주세요."
        }
    }

    // MARK: Settings

    func updateSettings(_ change: (inout MenuTuckSettings) -> Void) {
        var settings = model.settings
        change(&settings)
        guard settings != model.settings else { return }
        let old = model.settings
        model.settings = settings
        settingsStore.save(settings)
        if old.alwaysHiddenSectionEnabled != settings.alwaysHiddenSectionEnabled {
            setState(model.barState, restartAutoHide: false)
            scheduleRescan(scope: .known)
        }
        if old.toggleHotKey != settings.toggleHotKey || old.floatingBarHotKey != settings.floatingBarHotKey {
            registerHotKeys()
        }
    }

    func setHotKeyRecording(_ recording: Bool) {
        model.isRecordingHotKey = recording
        if recording { hotKeys.unregisterAll() } else { registerHotKeys() }
    }

    func registerHotKeys() {
        guard !model.isRecordingHotKey else { return }
        var failed: [String] = []
        if !hotKeys.register(model.settings.toggleHotKey, for: .toggle, handler: { [weak self] in
            guard let self else { return }
            self.setState(self.model.barState.toggled, source: "hotkey")
        }) { failed.append(model.settings.toggleHotKey?.displayString ?? "") }
        if !hotKeys.register(model.settings.floatingBarHotKey, for: .floatingBar, handler: { [weak self] in
            self?.toggleFloatingBar(onPointerScreen: true)
        }) { failed.append(model.settings.floatingBarHotKey?.displayString ?? "") }
        if !failed.isEmpty {
            model.statusMessage = "단축키를 등록하지 못했습니다(다른 앱이 사용 중일 수 있음): \(failed.joined(separator: ", "))"
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
        } catch {
            model.statusMessage = "로그인 항목 변경 실패: \(error.localizedDescription)"
        }
        model.launchAtLogin = LoginItem.isEnabled
    }

    /// Clears saved divider positions and relaunches so the default order is restored.
    func resetControlItemPositions() {
        ControlItems.forgetSavedPositions()
        sectionMemoryStore.clear()  // sections are relative to the dividers being reset
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let bundleURL = Bundle.main.bundleURL
        stop()
        // Quit first so the new instance does not see this one and exit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, _ in }
            NSApp.terminate(nil)
        }
    }

    func openSettings(tab: SettingsTab? = nil) {
        if let tab { model.settingsTab = tab }
        settingsWindow.show()
        refreshPermissions(includeLoginItem: true)
        Task { await rescan(scope: .full) }
    }
}
