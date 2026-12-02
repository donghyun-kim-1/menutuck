import AppKit
import CoreGraphics

/// Takes clicks on the clock (and the corner right of it) before the system sees them, while
/// `shouldIntercept` says so. The system would swallow them anyway while it hides apps for
/// MenuTuck; taking them lets MenuTuck act at once instead of waiting to see whether anything
/// happened, and keeps them from reaching anything else.
///
/// Clicks MenuTuck posts itself carry `ownEventMarker` and always pass.
@MainActor
final class ClockClickInterceptor {
    /// Set on events MenuTuck posts, in `eventSourceUserData`.
    nonisolated static let ownEventMarker: Int64 = 0x4D54_434C  // "MTCL"

    var shouldIntercept: (CGPoint) -> Bool = { _ in false }
    var onClick: (CGPoint) -> Void = { _ in }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// The mouse-up that belongs to a taken mouse-down is taken too.
    private var swallowingUp = false

    var isRunning: Bool { tap != nil }
    /// The last left mouse-down the user made anywhere (for telling apart a close the user asked
    /// for from one the system made).
    private(set) var lastUserMouseDownAt: Date?

    /// Returns false when the tap cannot be created (no Accessibility permission).
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let interceptor = Unmanaged<ClockClickInterceptor>.fromOpaque(refcon).takeUnretainedValue()
                // The tap's source is on the main run loop.
                return MainActor.assumeIsolated { interceptor.handle(type: type, event: event) }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        swallowingUp = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        case .leftMouseDown:
            guard event.getIntegerValueField(.eventSourceUserData) != Self.ownEventMarker else {
                return Unmanaged.passUnretained(event)
            }
            lastUserMouseDownAt = Date()
            guard shouldIntercept(event.location) else { return Unmanaged.passUnretained(event) }
            swallowingUp = true
            let point = event.location
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.onClick(point) }
            }
            return nil
        case .leftMouseUp:
            guard swallowingUp, event.getIntegerValueField(.eventSourceUserData) != Self.ownEventMarker
            else { return Unmanaged.passUnretained(event) }
            swallowingUp = false
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }
}
