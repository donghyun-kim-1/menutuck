import AppKit
import MenuTuckCore
import MenuTuckPrivate

enum HidingBackendKind: String, Encodable {
    /// Wide divider pushes items off screen (macOS 14–26).
    case dividerLength
    /// The system hides apps through MenuBarClientCore assessment mode (macOS 27+).
    case assessmentMode

    var displayName: String {
        switch self {
        case .dividerLength: "구분자 폭 (macOS 26 이하 방식)"
        case .assessmentMode: "시스템 숨김 (macOS 27 Assessment Mode, 앱 단위)"
        }
    }
}

struct HidingContext {
    let entries: [VisibilityPlan.Entry]
    let runningBundleIDs: Set<String>
    let alwaysHiddenEnabled: Bool
}

/// Turns a bar state into something on screen.
@MainActor
protocol HidingBackend: AnyObject {
    var kind: HidingBackendKind { get }
    /// The last plan computed (assessment mode only).
    var plan: VisibilityPlan? { get }
    var onError: ((String) -> Void)? { get set }
    func apply(_ state: BarState, context: HidingContext)
    func stop()
}

@MainActor
final class DividerLengthHiding: HidingBackend {
    let kind = HidingBackendKind.dividerLength
    let plan: VisibilityPlan? = nil
    var onError: ((String) -> Void)?
    private let controls: ControlItems

    init(controls: ControlItems) { self.controls = controls }

    func apply(_ state: BarState, context: HidingContext) {
        controls.apply(state, alwaysHiddenEnabled: context.alwaysHiddenEnabled)
    }

    func stop() {}
}

@MainActor
final class AssessmentModeHiding: HidingBackend {
    let kind = HidingBackendKind.assessmentMode
    private(set) var plan: VisibilityPlan?
    var onError: ((String) -> Void)?

    private let controls: ControlItems
    private let session = MTAssessmentModeSession()
    private var activePlan: VisibilityPlan?
    private let ownBundleID = Bundle.main.bundleIdentifier ?? "dev.menutuck.MenuTuck"
    /// How many times the system was asked to (re)hide. Each one makes the bar re-lay out.
    private(set) var activationCount = 0

    /// Timeline of requests to the system, for the flicker test.
    struct Event {
        let at: Date
        let kind: String
    }
    private(set) var events: [Event] = []
    private func record(_ kind: String) {
        events.append(Event(at: Date(), kind: kind))
        if events.count > 500 { events.removeFirst(events.count - 500) }
    }

    init(controls: ControlItems) { self.controls = controls }

    /// MenuBarAgent takes about 0.3–0.5 s to redraw after a request is applied. Requests sent faster
    /// than that are drawn out of phase (an earlier state shows up after a later one). So requests are
    /// spaced at least this far apart, and changes in between collapse into the latest one.
    static let minimumRequestSpacing: TimeInterval = 0.2
    private var lastRequestAt: Date?
    private var deferred: (state: BarState, context: HidingContext)?
    private var deferTimer: Timer?

    func apply(_ state: BarState, context: HidingContext) {
        // The toggle and dividers follow the user immediately; only the system request is paced.
        controls.applyMarkers(state, alwaysHiddenEnabled: context.alwaysHiddenEnabled)
        if let last = lastRequestAt {
            let wait = Self.minimumRequestSpacing - Date().timeIntervalSince(last)
            if wait > 0 {
                deferred = (state, context)
                if deferTimer == nil {
                    let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            self.deferTimer = nil
                            if let pending = self.deferred {
                                self.deferred = nil
                                self.request(pending.state, context: pending.context)
                            }
                        }
                    }
                    RunLoop.main.add(timer, forMode: .common)  // also while a menu is tracked
                    deferTimer = timer
                }
                return
            }
        }
        request(state, context: context)
    }

    private func request(_ state: BarState, context: HidingContext) {
        // Run from /Applications, MenuTuck's toggle stays visible while the system hides items. Run
        // from anywhere else, the system hides the toggle too (see AppLocation); then only the
        // collapsed state hides anything, so expanding always brings the toggle back (always-hidden
        // items are shown while expanded in that case).
        let revealed = AppLocation.isInApplicationsFolder || state == .collapsed
            ? state.revealedSections : BarState.expandedAll.revealedSections
        let alwaysAllowed: Set<String> = [ownBundleID]
        let plan = VisibilityPlan.make(
            entries: context.entries, revealed: revealed,
            runningBundleIDs: context.runningBundleIDs.union(alwaysAllowed), alwaysAllowed: alwaysAllowed
        )
        self.plan = plan
        if plan.concealsNothing {
            if session.isActive {
                session.invalidate()
                record("invalidate")
                lastRequestAt = Date()
            }
            activePlan = nil
            return
        }
        // Re-activating is cheap but makes the bar re-lay out, so only do it when something changed.
        guard plan != activePlan || !session.isActive else { return }
        var detail = ""
        if let old = activePlan {
            let added = plan.concealedBundleIDs.subtracting(old.concealedBundleIDs).sorted()
            let removed = old.concealedBundleIDs.subtracting(plan.concealedBundleIDs).sorted()
            let allowedDelta = plan.allowedBundleIDs.symmetricDifference(old.allowedBundleIDs).count
            let systemChanged = plan.allowedSystemItems != old.allowedSystemItems
            detail = "[숨김+\(added) 숨김-\(removed) 허용차이 \(allowedDelta)\(systemChanged ? " 시스템항목변경" : "")]"
        }
        record((session.isActive ? "replace" : "activate") + detail)
        lastRequestAt = Date()
        activePlan = plan
        activationCount += 1
        Log.app.notice("assessment activate #\(self.activationCount) concealed=\(plan.concealedBundleIDs.sorted(), privacy: .public) hiddenSystem=\(SystemMenuExtra.allRawValues.subtracting(plan.allowedSystemItems).sorted(), privacy: .public)")
        session.activate(
            withAllowedSystemItems: plan.allowedSystemItems.sorted().map { NSNumber(value: $0) },
            allowedBundleIdentifiers: plan.allowedBundleIDs.sorted()
        ) { [weak self] error in
            // MTAssessmentModeSession always calls back on the main queue.
            MainActor.assumeIsolated {
                self?.record(error == nil ? "applied" : "failed")
                guard let self, let error else { return }
                Log.app.error("Assessment mode activation failed: \(error.localizedDescription, privacy: .public)")
                self.activePlan = nil
                self.onError?("시스템 숨김을 켜지 못했습니다: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        deferTimer?.invalidate()
        deferTimer = nil
        deferred = nil
        session.invalidate()
        activePlan = nil
    }

    /// Makes the next `apply` ask the system again even when the plan has not changed. An app
    /// relaunched within a moment leaves the plan as it was (same bundle ID) but is a new process.
    func requestAgainOnNextApply() {
        activePlan = nil
    }

    /// Whether the system is hiding apps for MenuTuck right now.
    var isConcealing: Bool { session.isActive }

    /// The last request, suspension or applied answer: the bar redraws after each.
    var lastActivityAt: Date? { events.last?.at }

    /// Withdraws the system request for a moment. While it is active, macOS swallows a click on the
    /// clock (Notification Center does not open); see `AppController.passClockClickThrough`.
    /// The next `apply` asks again.
    func suspend() {
        guard session.isActive else { return }
        session.invalidate()
        record("suspend")
    }
}

extension AppController {
    var hidingEvents: [AssessmentModeHiding.Event] { (hidingBackendForTests as? AssessmentModeHiding)?.events ?? [] }
}

enum HidingBackendFactory {
    /// `--hiding-backend=length|assessment` overrides automatic selection (for testing).
    @MainActor
    static func make(controls: ControlItems) -> HidingBackend {
        let prefix = "--hiding-backend="
        let override = CommandLine.arguments.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        let assessmentAvailable = MTAssessmentModeSession.isAvailable
        switch override {
        case "length": return DividerLengthHiding(controls: controls)
        case "assessment" where assessmentAvailable: return AssessmentModeHiding(controls: controls)
        default:
            let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
            return major >= 27 && assessmentAvailable
                ? AssessmentModeHiding(controls: controls) : DividerLengthHiding(controls: controls)
        }
    }
}
