import AppKit

/// A still picture of a menu bar laid over it for a moment. While MenuTuck withdraws the system's
/// hiding request (so a clock click can reach Notification Center), the bar briefly redraws with
/// the hidden items; the picture keeps showing the bar as it was. It never takes clicks.
///
/// The window is made once and then only turned transparent, never taken off screen: ordering it
/// out while Notification Center is open makes the system close Notification Center again
/// (measured on macOS 27.2).
@MainActor
final class MenuBarCover {
    private var window: NSWindow?
    private var imageView: NSImageView?

    private(set) var isShown = false
    /// Tests turn this on so their captures see what a person sees.
    var visibleToCaptures = false

    /// - Parameter frame: the strip's frame in global top-left coordinates.
    func show(_ image: CGImage, frame: CGRect) {
        let appKitFrame = CGRect(x: frame.minX, y: ScreenGeometry.primaryHeight - frame.maxY,
                                 width: frame.width, height: frame.height)
        let window = self.window ?? makeWindow(frame: appKitFrame)
        window.sharingType = visibleToCaptures ? .readOnly : .none  // out of MenuTuck's own captures
        if window.frame != appKitFrame { window.setFrame(appKitFrame, display: false) }
        imageView?.frame = CGRect(origin: .zero, size: appKitFrame.size)
        imageView?.image = NSImage(cgImage: image, size: appKitFrame.size)
        window.alphaValue = 1
        if !window.isVisible { window.orderFrontRegardless() }
        isShown = true
    }

    func hide() {
        window?.alphaValue = 0
        isShown = false
    }

    /// Takes the window away for good (when MenuTuck stops).
    func close() {
        window?.orderOut(nil)
        window = nil
        imageView = nil
        isShown = false
    }

    private func makeWindow(frame: CGRect) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        // Above the menu bar and its items.
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSImageView(frame: CGRect(origin: .zero, size: frame.size))
        view.imageScaling = .scaleAxesIndependently
        window.contentView = view
        self.window = window
        imageView = view
        return window
    }
}
