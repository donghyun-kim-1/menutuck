import AppKit

/// Still pictures of the menu bars laid over them for a moment. While MenuTuck withdraws the
/// system's hiding request (so a clock click can reach Notification Center), every display's bar
/// briefly redraws with the hidden items; the pictures keep showing the bars as they were. They
/// never take clicks.
///
/// The windows are made once and then only turned transparent, never taken off screen: ordering
/// one out while Notification Center is open makes the system close Notification Center again
/// (measured on macOS 27.2).
@MainActor
final class MenuBarCover {
    private var windows: [(window: NSWindow, imageView: NSImageView)] = []

    private(set) var isShown = false
    /// Tests turn this on so their captures see what a person sees.
    var visibleToCaptures = false

    /// - Parameter strips: each display's menu bar picture and frame (global, top-left origin).
    func show(_ strips: [(frame: CGRect, image: CGImage)]) {
        guard !strips.isEmpty else { return }
        while windows.count < strips.count { windows.append(makeWindow()) }
        for (index, entry) in windows.enumerated() {
            guard index < strips.count else {
                entry.window.alphaValue = 0  // a display that went away
                continue
            }
            let strip = strips[index]
            let appKitFrame = CGRect(x: strip.frame.minX, y: ScreenGeometry.primaryHeight - strip.frame.maxY,
                                     width: strip.frame.width, height: strip.frame.height)
            let window = entry.window
            window.sharingType = visibleToCaptures ? .readOnly : .none  // out of MenuTuck's own captures
            if window.frame != appKitFrame { window.setFrame(appKitFrame, display: false) }
            entry.imageView.frame = CGRect(origin: .zero, size: appKitFrame.size)
            entry.imageView.image = NSImage(cgImage: strip.image, size: appKitFrame.size)
            window.alphaValue = 1
            if !window.isVisible { window.orderFrontRegardless() }
        }
        isShown = true
    }

    func hide() {
        for entry in windows { entry.window.alphaValue = 0 }
        isShown = false
    }

    /// Takes the windows away for good (when MenuTuck stops).
    func close() {
        for entry in windows { entry.window.orderOut(nil) }
        windows.removeAll()
        isShown = false
    }

    private func makeWindow() -> (window: NSWindow, imageView: NSImageView) {
        let frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        // Above the menu bar and its items.
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSImageView(frame: CGRect(origin: .zero, size: frame.size))
        view.imageScaling = .scaleAxesIndependently
        window.contentView = view
        return (window, view)
    }
}
