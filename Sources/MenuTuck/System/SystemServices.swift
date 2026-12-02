import AppKit
import ApplicationServices
import OSLog
import ServiceManagement

enum Log {
    static let subsystem = "dev.menutuck.MenuTuck"
    static let app = Logger(subsystem: subsystem, category: "app")
    static let scan = Logger(subsystem: subsystem, category: "scan")
    static let capture = Logger(subsystem: subsystem, category: "capture")
    static let interaction = Logger(subsystem: subsystem, category: "interaction")
}

enum Permissions {
    /// Required: reading menu bar items and pressing them.
    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    /// Optional: item images. Without it MenuTuck shows app icons.
    static var hasScreenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
    }

    enum Pane: String {
        case accessibility = "Privacy_Accessibility"
        case screenRecording = "Privacy_ScreenCapture"
    }

    static func openSystemSettings(_ pane: Pane) {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)")!
        NSWorkspace.shared.open(url)
    }
}

enum LoginItem {
    /// Only meaningful when running from an .app bundle.
    static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    static var isEnabled: Bool { isAvailable && SMAppService.mainApp.status == .enabled }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Screen geometry helpers. AppKit uses bottom-left origins; Accessibility, CGEvent and
/// ScreenCaptureKit use a global top-left origin anchored at the primary display.
enum ScreenGeometry {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func topLeftRect(fromAppKit rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func appKitPoint(fromTopLeft point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    static func menuBarHeight(of screen: NSScreen) -> CGFloat {
        CaptureGeometry.menuBarHeight(screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
    }

    static func isMouseInMenuBar() -> Bool {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return false }
        return mouse.y >= screen.frame.maxY - menuBarHeight(of: screen)
    }

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

import MenuTuckCore

enum WindowList {
    /// Frames of on-screen Notification Center windows (for diagnosis).
    static func notificationCenterWindowFrames() -> [CGRect] {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui")
            .map(\.processIdentifier))
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return info.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: boundsDict)
        }
    }

    /// On-screen Notification Center panels. The open panel covers the screen (2560×1440 measured on
    /// macOS 27.2); notification banners from the same process are far smaller and do not count.
    static func notificationCenterPanelCount() -> Int {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui")
            .map(\.processIdentifier))
        guard !pids.isEmpty,
              let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return 0 }
        return info.filter { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return false }
            return bounds.height > 400
        }.count
    }

    /// On-screen windows of one process (popovers and panels an item opens show up here).
    static func ownerWindowCount(pid: pid_t) -> Int {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]
        else { return 0 }
        return info.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }.count
    }

    /// True while any app shows a menu or popover below the menu bar.
    static func isMenuOpen() -> Bool {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]
        else { return false }
        let windows = info.compactMap { entry -> MenuActivityDetector.Window? in
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }
            return .init(ownerPID: pid, layer: layer, bounds: bounds)
        }
        let height = NSScreen.main.map(ScreenGeometry.menuBarHeight(of:)) ?? 37
        return MenuActivityDetector.isMenuOpen(
            windows: windows,
            popUpMenuLayer: Int(CGWindowLevelForKey(.popUpMenuWindow)),
            menuBarHeight: height,
            excludingPID: ProcessInfo.processInfo.processIdentifier
        )
    }
}
