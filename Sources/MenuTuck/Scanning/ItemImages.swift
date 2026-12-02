import AppKit
import CryptoKit
import MenuTuckCore
import ScreenCaptureKit

/// Captures item images. On macOS 27 every status item is drawn inside MenuBarAgent's full-width
/// menu bar window, so there is no per-item window to capture. Instead MenuTuck captures each
/// display's menu bar strip once and crops items out by their Accessibility frames. Items that
/// are hidden (off screen) cannot be captured; their last image is kept in the cache.
final class MenuBarImageCapturer {
    struct Target {
        let id: String
        let frame: CGRect
    }

    /// A captured item picture with the bar background removed.
    struct Crop {
        let image: CGImage
        let scale: CGFloat
        /// Monochrome: draw as a template image in the current text colour.
        let isTemplate: Bool
    }

    struct DisplayInfo {
        let scale: CGFloat
        let menuBarHeight: CGFloat
    }

    /// Returns crops keyed by target ID, plus the scale each crop was taken at.
    func capture(_ targets: [Target]) async -> [String: Crop] {
        guard !targets.isEmpty, CGPreflightScreenCaptureAccess() else { return [:] }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let myPID = ProcessInfo.processInfo.processIdentifier
            // Keep MenuTuck's own floating bar out of the picture.
            let ownWindows = content.windows.filter {
                $0.owningApplication?.processID == myPID && $0.windowLayer != Int(CGWindowLevelForKey(.statusWindow))
            }
            var result: [String: Crop] = [:]
            for display in content.displays {
                let info = await MainActor.run { Self.info(for: display.displayID) }
                let strip = CGRect(x: display.frame.minX, y: display.frame.minY,
                                   width: display.frame.width, height: info.menuBarHeight)
                let onThisDisplay = targets.filter {
                    CaptureGeometry.cropRect(itemFrame: $0.frame, stripRect: strip, scale: 1) != nil
                }
                guard !onThisDisplay.isEmpty else { continue }

                let config = SCStreamConfiguration()
                config.sourceRect = CGRect(x: 0, y: 0, width: strip.width, height: strip.height)
                config.width = Int((strip.width * info.scale).rounded())
                config.height = Int((strip.height * info.scale).rounded())
                config.showsCursor = false
                let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

                for target in onThisDisplay {
                    guard let rect = CaptureGeometry.cropRect(itemFrame: target.frame, stripRect: strip, scale: info.scale),
                          let crop = image.cropping(to: rect)
                    else { continue }
                    let icon = IconImage.transparent(crop)
                    result[target.id] = Crop(image: icon.image, scale: info.scale, isTemplate: icon.isTemplate)
                }
            }
            return result
        } catch {
            Log.capture.error("Menu bar capture failed: \(error.localizedDescription, privacy: .public)")
            return [:]
        }
    }

    /// The whole menu bar strip of every display, left to right. Used by the self-test so a
    /// person (or a reviewer) can see what the menu bar actually looked like.
    func captureStrips() async -> [CGImage] {
        await captureStripsWithFrames().map(\.image)
    }

    /// The menu bar strip of the display that contains `point` (global, top-left origin), with
    /// the strip's own global frame.
    func captureStrip(containing point: CGPoint) async -> (frame: CGRect, image: CGImage)? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: {
                point.x >= $0.frame.minX && point.x <= $0.frame.maxX && point.y >= $0.frame.minY && point.y < $0.frame.maxY
            }) else { return nil }
            let info = await MainActor.run { Self.info(for: display.displayID) }
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: 0, y: 0, width: display.frame.width, height: info.menuBarHeight)
            config.width = Int((display.frame.width * info.scale).rounded())
            config.height = Int((info.menuBarHeight * info.scale).rounded())
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: config)
            let frame = CGRect(x: display.frame.minX, y: display.frame.minY, width: display.frame.width, height: info.menuBarHeight)
            return (frame, image)
        } catch {
            Log.capture.error("Strip capture failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Like `captureStrips`, with each display's global frame (top-left origin).
    func captureStripsWithFrames() async -> [(frame: CGRect, image: CGImage)] {
        guard CGPreflightScreenCaptureAccess() else { return [] }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            var images: [(frame: CGRect, image: CGImage)] = []
            for display in content.displays.sorted(by: { $0.frame.minX < $1.frame.minX }) {
                let info = await MainActor.run { Self.info(for: display.displayID) }
                let config = SCStreamConfiguration()
                config.sourceRect = CGRect(x: 0, y: 0, width: display.frame.width, height: info.menuBarHeight)
                config.width = Int((display.frame.width * info.scale).rounded())
                config.height = Int((info.menuBarHeight * info.scale).rounded())
                config.showsCursor = false
                let filter = SCContentFilter(display: display, excludingWindows: [])
                images.append((display.frame, try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)))
            }
            return images
        } catch {
            Log.capture.error("Strip capture failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    @MainActor
    private static func info(for displayID: CGDirectDisplayID) -> DisplayInfo {
        let screen = NSScreen.screens.first { ScreenGeometry.displayID(of: $0) == displayID }
        return DisplayInfo(
            scale: screen?.backingScaleFactor ?? 2,
            menuBarHeight: screen.map(ScreenGeometry.menuBarHeight(of:)) ?? 37
        )
    }
}

/// Item images in memory and on disk (Application Support/MenuTuck/ItemImages), so hidden items
/// still have a picture after a relaunch.
@MainActor
final class ItemImageCache {
    /// Bumped when the stored format changes; older files are discarded on launch.
    /// 2: transparent background, template flag in the file name.
    private static let formatVersion = "2"

    private var memory: [String: NSImage] = [:]
    private let directory: URL?
    private let ioQueue = DispatchQueue(label: "dev.menutuck.image-cache", qos: .utility)

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        directory = base?.appendingPathComponent("MenuTuck/ItemImages", isDirectory: true)
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let marker = directory.appendingPathComponent(".format")
        if (try? String(contentsOf: marker, encoding: .utf8)) != Self.formatVersion {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for file in files { try? FileManager.default.removeItem(at: file) }
            try? Self.formatVersion.write(to: marker, atomically: true, encoding: .utf8)
        }
    }

    func image(for id: String) -> NSImage? {
        if let image = memory[id] { return image }
        for template in [false, true] {
            guard let url = fileURL(for: id, template: template), let image = NSImage(contentsOf: url) else { continue }
            image.isTemplate = template
            memory[id] = image
            return image
        }
        return nil
    }

    @discardableResult
    func store(_ crop: MenuBarImageCapturer.Crop, for id: String) -> NSImage {
        let cgImage = crop.image
        let pointSize = NSSize(width: CGFloat(cgImage.width) / crop.scale, height: CGFloat(cgImage.height) / crop.scale)
        let image = NSImage(cgImage: cgImage, size: pointSize)
        image.isTemplate = crop.isTemplate
        memory[id] = image
        if let url = fileURL(for: id, template: crop.isTemplate), let stale = fileURL(for: id, template: !crop.isTemplate) {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            rep.size = pointSize  // records the resolution so it reloads at the right point size
            if let png = rep.representation(using: .png, properties: [:]) {
                ioQueue.async {
                    try? FileManager.default.removeItem(at: stale)
                    try? png.write(to: url, options: .atomic)
                }
            }
        }
        return image
    }

    func removeAll() {
        memory.removeAll()
        guard let directory else { return }
        ioQueue.async {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.lastPathComponent != ".format" { try? FileManager.default.removeItem(at: file) }
        }
    }

    private func fileURL(for id: String, template: Bool) -> URL? {
        let digest = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent("\(digest)\(template ? "-t" : "").png")
    }
}

/// Removes the menu bar background from a captured item (see `IconBackground`).
enum IconImage {
    static func transparent(_ image: CGImage) -> (image: CGImage, isTemplate: Bool) {
        let width = image.width, height = image.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space, bitmapInfo: info) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return (image, false) }
        let result = IconBackground.remove(pixels: pixels, width: width, height: height)
        let data = Data(result.pixels) as CFData
        guard let provider = CGDataProvider(data: data),
              let output = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                   bytesPerRow: bytesPerRow, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
                                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return (image, false) }
        return (output, result.isMonochrome)
    }
}
