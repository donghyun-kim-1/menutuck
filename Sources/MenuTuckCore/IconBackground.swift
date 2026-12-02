/// Turns a menu bar item crop (icon drawn over the bar's tinted background) into an icon on a
/// transparent background, so it looks right anywhere — e.g. on the floating bar.
///
/// The background is estimated per row from the crop's left and right edge columns (items have a
/// few points of padding there) and interpolated across. Each pixel's alpha comes from how far it
/// is from that background; its colour is then "un-blended" (the background contribution removed)
/// so anti-aliased edges keep the icon's own colour instead of a halo.
public enum IconBackground {
    public struct Result: Equatable, Sendable {
        /// RGBA, 8 bits per channel, premultiplied alpha, row-major.
        public var pixels: [UInt8]
        /// True when every visible pixel is (nearly) grey: the icon can be drawn as a template image
        /// in the current text colour, which keeps white-on-dark captures readable on light panels.
        public var isMonochrome: Bool
    }

    /// Distance (max channel difference, 0–255) below which a pixel is background.
    public static let transparentBelow = 10
    /// Distance above which a pixel is fully opaque icon.
    public static let opaqueAbove = 56

    /// - Parameter pixels: RGBA, 8 bits per channel, opaque (alpha 255), row-major.
    public static func remove(pixels: [UInt8], width: Int, height: Int) -> Result {
        guard width >= 4, height >= 1, pixels.count == width * height * 4 else {
            return Result(pixels: pixels, isMonochrome: false)
        }
        var output = [UInt8](repeating: 0, count: pixels.count)
        var colourfulPixels = 0
        var visiblePixels = 0
        let edge = min(2, width / 4)

        // Pass 1: background per pixel and distance from it.
        var backgrounds = [[Double]](repeating: [0, 0, 0], count: width * height)
        var distances = [Double](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = y * width * 4
            let left = average(pixels, row: row, columns: 0..<edge)
            let right = average(pixels, row: row, columns: (width - edge)..<width)
            for x in 0..<width {
                let t = Double(x) / Double(width - 1)
                let background = (0..<3).map { left[$0] + (right[$0] - left[$0]) * t }
                let i = row + x * 4
                backgrounds[y * width + x] = background
                distances[y * width + x] = (0..<3).map { abs(Double(pixels[i + $0]) - background[$0]) }.max()!
            }
        }
        // Full opacity is reached at (most of) the icon's own contrast, so anti-aliased edges get
        // partial alpha instead of turning into an opaque grey fringe.
        let contrast = distances.max() ?? 0
        let opaque = max(Double(opaqueAbove), contrast * 0.85)

        // Pass 2: alpha and un-blended colour.
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let background = backgrounds[y * width + x]
                let colour = (0..<3).map { Double(pixels[i + $0]) }
                let distance = distances[y * width + x]
                let alpha = clamp((distance - Double(transparentBelow)) / (opaque - Double(transparentBelow)))
                guard alpha > 0.01 else { continue }  // stays fully transparent (zeros)
                // Un-blend: observed = alpha * icon + (1 - alpha) * background.
                let icon = (0..<3).map { clamp((colour[$0] - (1 - alpha) * background[$0]) / alpha, upper: 255) }
                for c in 0..<3 { output[i + c] = UInt8((icon[c] * alpha).rounded()) }
                output[i + 3] = UInt8((alpha * 255).rounded())
                if alpha > 0.5 {
                    visiblePixels += 1
                    if icon.max()! - icon.min()! > 40 { colourfulPixels += 1 }
                }
            }
        }
        let monochrome = visiblePixels > 0 && Double(colourfulPixels) / Double(visiblePixels) < 0.05
        return Result(pixels: output, isMonochrome: monochrome)
    }

    private static func average(_ pixels: [UInt8], row: Int, columns: Range<Int>) -> [Double] {
        var sum = [0.0, 0.0, 0.0]
        for x in columns {
            for c in 0..<3 { sum[c] += Double(pixels[row + x * 4 + c]) }
        }
        return sum.map { $0 / Double(columns.count) }
    }

    private static func clamp(_ value: Double, upper: Double = 1) -> Double {
        min(max(value, 0), upper)
    }
}
