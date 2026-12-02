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
        /// Read again after the shots to make sure the item did not move meanwhile.
        var element: AXUIElement?
        /// Accept the picture even if it changed between the two shots (see `CaptureCheck`).
        var mayChange = false
    }

    /// What became of each target.
    struct Outcome {
        var crops: [String: Crop] = [:]
        /// Changed between the two shots while staying put: live content or still animating.
        var changing: Set<String> = []
        /// Moved, or nothing was drawn there.
        var rejected: Set<String> = []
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

    /// Photographs each display's strip twice, a moment apart, and keeps a target's picture only if
    /// it is the same in both shots, its frame has not moved, and something is drawn there. A
    /// picture of an item that is still sliding or fading in would otherwise stay in the cache.
    func capture(_ targets: [Target]) async -> Outcome {
        var outcome = Outcome()
        guard !targets.isEmpty, CGPreflightScreenCaptureAccess() else { return outcome }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let myPID = ProcessInfo.processInfo.processIdentifier
            // Keep MenuTuck's own floating bar out of the picture.
            let ownWindows = content.windows.filter {
                $0.owningApplication?.processID == myPID && $0.windowLayer != Int(CGWindowLevelForKey(.statusWindow))
            }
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
                let first = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                try? await Task.sleep(for: .seconds(CaptureCheck.secondShotDelay))
                let second = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

                for target in onThisDisplay {
                    guard let rect = CaptureGeometry.cropRect(itemFrame: target.frame, stripRect: strip, scale: info.scale),
                          let firstCrop = first.cropping(to: rect), let secondCrop = second.cropping(to: rect),
                          let firstPixels = IconImage.rgba(firstCrop), let secondPixels = IconImage.rgba(secondCrop)
                    else { continue }
                    if let element = target.element {
                        AXUIElementSetMessagingTimeout(element, 0.2)
                        guard let now = AXRead.frame(element), CaptureCheck.isSameFrame(target.frame, now) else {
                            outcome.rejected.insert(target.id)
                            continue
                        }
                    }
                    if !target.mayChange, !CaptureCheck.isStill(firstPixels, secondPixels) {
                        outcome.changing.insert(target.id)
                        continue
                    }
                    let icon = IconImage.transparent(pixels: secondPixels, width: secondCrop.width, height: secondCrop.height)
                    guard let icon, CaptureCheck.hasContent(icon.pixels) else {
                        outcome.rejected.insert(target.id)
                        continue
                    }
                    outcome.crops[target.id] = Crop(image: icon.image, scale: info.scale, isTemplate: icon.isTemplate)
                }
            }
            return outcome
        } catch {
            Log.capture.error("Menu bar capture failed: \(error.localizedDescription, privacy: .public)")
            return outcome
        }
    }

    /// The whole menu bar strip of every display, left to right. Used by the self-test so a
    /// person (or a reviewer) can see what the menu bar actually looked like.
    func captureStrips() async -> [CGImage] {
        await captureStripsWithFrames().map(\.image)
    }

    /// The menu bar strip of every display, taken at the same time, each with the strip's own
    /// global frame (top-left origin). A display that fails to capture is left out.
    func captureMenuBarStrips() async -> [(frame: CGRect, image: CGImage)] {
        guard CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        else { return [] }
        var shots: [(CGDirectDisplayID, CGRect, SCStreamConfiguration)] = []
        for display in content.displays {
            let info = await MainActor.run { Self.info(for: display.displayID) }
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: 0, y: 0, width: display.frame.width, height: info.menuBarHeight)
            config.width = Int((display.frame.width * info.scale).rounded())
            config.height = Int((info.menuBarHeight * info.scale).rounded())
            config.showsCursor = false
            let frame = CGRect(x: display.frame.minX, y: display.frame.minY, width: display.frame.width, height: info.menuBarHeight)
            shots.append((display.displayID, frame, config))
        }
        let displays = Dictionary(uniqueKeysWithValues: content.displays.map { ($0.displayID, $0) })
        return await withTaskGroup(of: (frame: CGRect, image: CGImage)?.self) { group in
            for (id, frame, config) in shots {
                guard let display = displays[id] else { continue }
                group.addTask {
                    do {
                        let image = try await SCScreenshotManager.captureImage(
                            contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: config)
                        return (frame, image)
                    } catch {
                        Log.capture.error("Strip capture failed: \(error.localizedDescription, privacy: .public)")
                        return nil
                    }
                }
            }
            var strips: [(frame: CGRect, image: CGImage)] = []
            for await strip in group { if let strip { strips.append(strip) } }
            // A stable order keeps each cover window on the same display.
            return strips.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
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
    /// 3: drops pictures taken while items were still moving (before capture checks existed).
    private static let formatVersion = "3"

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
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let info = CGImageAlphaInfo.premultipliedLast.rawValue

    /// The image as RGBA, 8 bits per channel, premultiplied, row-major.
    static func rgba(_ image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space, bitmapInfo: info) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// Removes the bar background from RGBA pixels (see `rgba`).
    static func transparent(pixels: [UInt8], width: Int, height: Int)
        -> (image: CGImage, pixels: [UInt8], isTemplate: Bool)?
    {
        let result = IconBackground.remove(pixels: pixels, width: width, height: height)
        let data = Data(result.pixels) as CFData
        guard let provider = CGDataProvider(data: data),
              let output = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                   bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
                                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return (output, result.pixels, result.isMonochrome)
    }
}
