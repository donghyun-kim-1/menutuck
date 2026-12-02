import AppKit
import MenuTuckCore
import ScreenCaptureKit

/// `MenuTuck --floating-bar-snapshot`: photographs items while shown, collapses, opens the floating
/// bar and saves a picture of just that panel (light and dark appearance), for design review.
/// Output: ~/Library/Logs/MenuTuck/floating-bar-<appearance>.png.
extension AppController {
    func runFloatingBarSnapshotAndQuit() async {
        suspendAutoHideForTests = true
        start()
        await waitForStartup()
        setState(.expandedAll, restartAutoHide: false, source: "snapshot")
        try? await Task.sleep(for: .milliseconds(900))
        await rescan(captureImages: false, scope: .full)
        imageCapturedAt.removeAll()  // take fresh pictures with the current background removal
        await captureVisibleItemImages()
        setState(.collapsed, restartAutoHide: false, source: "snapshot")
        try? await Task.sleep(for: .milliseconds(800))

        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Logs/MenuTuck", isDirectory: true)
        let anchor = NSPoint(x: (NSScreen.main?.visibleFrame.maxX ?? 1200) - 200, y: NSScreen.main?.visibleFrame.maxY ?? 800)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            floatingBar.show(anchor: anchor)
            try? await Task.sleep(for: .milliseconds(600))
            if let number = floatingBar.windowNumber, let image = await Self.captureWindow(number) {
                let url = logs.appendingPathComponent("floating-bar-\(name).png")
                if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    try? png.write(to: url)
                    print("saved \(url.path)")
                }
            }
            floatingBar.close()
        }
        NSApp.appearance = nil
        setState(.expanded, restartAutoHide: false, source: "snapshot-end")
        NSApp.terminate(nil)
    }

    private static func captureWindow(_ number: Int) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let window = content.windows.first(where: { $0.windowID == CGWindowID(number) })
        else { return nil }
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * 2)
        config.height = Int(window.frame.height * 2)
        config.showsCursor = false
        config.capturesShadowsOnly = false
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window),
                                                           configuration: config)
    }
}
