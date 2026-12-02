import AppKit
import ApplicationServices
import MenuTuckCore

/// Watches clicks on the menu bar.
///
/// - `onEmptyClick`: the user clicked an empty part of the menu bar. On macOS 27 the system also
///   hides MenuTuck's own toggle while it hides items for MenuTuck, so this (with the hotkey) is how
///   items are brought back from the menu bar itself.
/// - `onClockClick`: the user clicked the clock, which opens Notification Center.
@MainActor
final class MenuBarClickTrigger {
    var onEmptyClick: () -> Void = {}
    var isEnabled: () -> Bool = { false }
    var onClockClick: (CGPoint) -> Void = { _ in }

    private var monitor: Any?
    private let queue = DispatchQueue(label: "dev.menutuck.hit-test", qos: .userInitiated)

    func start() {
        guard monitor == nil else { return }
        // A global monitor sees clicks that go to other processes, including the menu bar.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleClick() }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handleClick() {
        guard ScreenGeometry.isMouseInMenuBar(), let point = CGEvent(source: nil)?.location else { return }
        // With Notification Center open, a click on the bar is how people close it: not a toggle.
        // Checked now, before it starts closing.
        let emptyClickEnabled = isEnabled() && WindowList.notificationCenterPanelCount() == 0
        queue.async { [weak self] in
            let result = Self.hitTest(point)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if SystemMenuExtra.isClock(identifier: result.identifier) {
                        self.onClockClick(point)
                    } else if emptyClickEnabled, MenuBarHitTest.isEmptySpace(found: result.found, role: result.role) {
                        self.onEmptyClick()
                    }
                }
            }
        }
    }

    /// The Accessibility element under a global top-left point.
    nonisolated static func hitTest(_ point: CGPoint) -> (found: Bool, role: String?, identifier: String?) {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.2)
        var element: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &element)
        guard status == .success, let element else { return (false, nil, nil) }
        return (true, AXRead.string(element, kAXRoleAttribute), AXRead.string(element, kAXIdentifierAttribute))
    }
}
