import AppKit
import ApplicationServices
import Carbon.HIToolbox
import MenuTuckCore

/// Synthesised input. Every coordinate here is global top-left (the Accessibility space).
enum EventActions {
    /// Presses an item the accessible way. Returns false when the app does not support it.
    static func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    /// A real click at `point`, after which the pointer goes straight back where the user had it.
    static func clickRestoringPointer(at point: CGPoint) async {
        let original = CGEvent(source: nil)?.location
        await click(at: point)
        if let original { CGWarpMouseCursorPosition(original) }
    }

    /// A click delivered to one process only. Events posted to a process do not go through the
    /// window server's cursor, so the pointer stays where the user left it.
    static func click(at point: CGPoint, toPID pid: pid_t) async {
        let source = CGEventSource(stateID: .hidSystemState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            else { continue }
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.postToPid(pid)
            if type == .leftMouseDown { try? await Task.sleep(for: .milliseconds(40)) }
        }
    }

    static func click(at point: CGPoint) async {
        let source = CGEventSource(stateID: .hidSystemState)
        post(.leftMouseDown, at: point, source: source)
        try? await Task.sleep(for: .milliseconds(40))
        post(.leftMouseUp, at: point, source: source)
    }

    /// Replays a ⌘-drag the way a person does it: press ⌘, move onto the item, press and hold,
    /// nudge past the drag threshold, glide to the target, release, release ⌘. Then puts the
    /// pointer back where the user left it.
    static func drag(_ plan: DragPlan) async {
        let source = CGEventSource(stateID: .combinedSessionState)
        let original = CGEvent(source: nil)?.location
        let command = CGEventFlags.maskCommand
        let direction: CGFloat = plan.end.x < plan.start.x ? -1 : 1

        postKey(UInt16(kVK_Command), down: true, flags: command, source: source)
        try? await Task.sleep(for: .milliseconds(60))
        post(.mouseMoved, at: plan.start, flags: command, source: source)
        try? await Task.sleep(for: .milliseconds(80))
        post(.leftMouseDown, at: plan.start, flags: command, source: source)
        try? await Task.sleep(for: .milliseconds(300))
        for nudge in stride(from: 2, through: 8, by: 2) {
            post(.leftMouseDragged, at: CGPoint(x: plan.start.x + direction * CGFloat(nudge), y: plan.start.y),
                 flags: command, source: source)
            try? await Task.sleep(for: .milliseconds(25))
        }
        for point in plan.waypoints {
            post(.leftMouseDragged, at: point, flags: command, source: source)
            try? await Task.sleep(for: .milliseconds(30))
        }
        try? await Task.sleep(for: .milliseconds(200))
        post(.leftMouseUp, at: plan.end, flags: command, source: source)
        try? await Task.sleep(for: .milliseconds(100))
        postKey(UInt16(kVK_Command), down: false, flags: [], source: source)
        try? await Task.sleep(for: .milliseconds(60))
        if let original { CGWarpMouseCursorPosition(original) }
    }

    private static func post(_ type: CGEventType, at point: CGPoint, flags: CGEventFlags = [], source: CGEventSource?) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
        else { return }
        event.flags = flags
        if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: 1) }
        // Lets MenuTuck's own clicks through its clock interceptor.
        event.setIntegerValueField(.eventSourceUserData, value: ClockClickInterceptor.ownEventMarker)
        event.post(tap: .cghidEventTap)
    }

    private static func postKey(_ keyCode: UInt16, down: Bool, flags: CGEventFlags, source: CGEventSource?) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }
}

/// Re-hides revealed items once the user is done with them.
@MainActor
final class AutoHideController {
    var delay: () -> TimeInterval = { 0 }
    var isInteractingWithMenuTuck: () -> Bool = { false }
    /// Whether the pointer rests on the revealed items. Only that postpones hiding; a pointer
    /// parked anywhere else in the menu bar (e.g. after clicking the toggle) must not.
    var isPointerOverRevealedItems: () -> Bool = { ScreenGeometry.isMouseInMenuBar() }
    /// A menu, popover or panel is open (postpones hiding).
    var isMenuOpen: () -> Bool = { WindowList.isMenuOpen() }
    var onHide: () -> Void = {}

    /// Every decision with its inputs, for diagnosing "it never hides" (bounded).
    private(set) var decisions: [String] = []

    private var revealedAt: Date?
    private var timer: Timer?

    /// Call whenever items were (re)revealed or used; restarts the countdown.
    func restart() {
        revealedAt = Date()
        schedule(after: max(0.5, min(delay(), 1)))
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        revealedAt = nil
    }

    private func schedule(after interval: TimeInterval) {
        timer?.invalidate()
        // Common modes: the countdown must keep running while a menu or a press is being tracked.
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func evaluate() {
        guard let revealedAt else { return }
        let context = AutoHidePolicy.Context(
            revealedAt: revealedAt, now: Date(), delay: delay(),
            isMouseInMenuBar: isPointerOverRevealedItems(),
            isMenuOpen: isMenuOpen(),
            isInteractingWithMenuTuck: isInteractingWithMenuTuck()
        )
        let decision = AutoHidePolicy.decide(context)
        let line = String(format: "%.1fs mouseInBar=%d menuOpen=%d menuTuck=%d → %@",
                          context.now.timeIntervalSince(revealedAt), context.isMouseInMenuBar ? 1 : 0,
                          context.isMenuOpen ? 1 : 0, context.isInteractingWithMenuTuck ? 1 : 0, "\(decision)")
        decisions.append(line)
        if decisions.count > 100 { decisions.removeFirst(decisions.count - 100) }
        Log.app.debug("autohide \(line, privacy: .public)")
        switch decision {
        case .hideNow:
            cancel()
            onHide()
        case .checkAgain(let interval):
            schedule(after: interval)
        case .never:
            timer = nil
        }
    }
}

/// Global shortcuts through Carbon's RegisterEventHotKey, which needs no extra permission.
@MainActor
final class HotKeyCenter {
    enum Action: UInt32 {
        case toggle = 1
        case floatingBar = 2
    }

    private static let signature: OSType = 0x4D54_636B  // 'MTck'
    fileprivate static weak var shared: HotKeyCenter?

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var handlerRef: EventHandlerRef?

    init() {
        HotKeyCenter.shared = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
            )
            guard status == noErr else { return status }
            let id = hotKeyID.id
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKeyCenter.shared?.fire(id) } }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }

    /// Registers (or with nil, clears) the shortcut for `action`. Returns false when macOS refuses
    /// it, usually because another app already owns that combination.
    @discardableResult
    func register(_ combo: KeyCombo?, for action: Action, handler: @escaping () -> Void) -> Bool {
        unregister(action)
        guard let combo else { return true }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode), combo.modifiers.carbonFlags,
            EventHotKeyID(signature: Self.signature, id: action.rawValue),
            GetApplicationEventTarget(), 0, &ref
        )
        guard status == noErr, let ref else {
            Log.app.error("RegisterEventHotKey failed for \(combo.displayString, privacy: .public): \(status)")
            return false
        }
        refs[action.rawValue] = ref
        handlers[action.rawValue] = handler
        return true
    }

    func unregister(_ action: Action) {
        if let ref = refs.removeValue(forKey: action.rawValue) { UnregisterEventHotKey(ref) }
        handlers.removeValue(forKey: action.rawValue)
    }

    func unregisterAll() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        handlers.removeAll()
    }

    fileprivate func fire(_ id: UInt32) { handlers[id]?() }
}
