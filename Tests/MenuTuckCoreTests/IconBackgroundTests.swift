import Testing
@testable import MenuTuckCore

@Suite("Icon background removal")
struct IconBackgroundTests {
    /// A width×height image filled with `background`, with `icon` drawn in columns `iconColumns`.
    func image(width: Int, height: Int, background: (UInt8, UInt8, UInt8), icon: (UInt8, UInt8, UInt8),
               iconColumns: Range<Int>) -> [UInt8] {
        var pixels: [UInt8] = []
        for _ in 0..<height {
            for x in 0..<width {
                let c = iconColumns.contains(x) ? icon : background
                pixels += [c.0, c.1, c.2, 255]
            }
        }
        return pixels
    }

    func alpha(_ result: IconBackground.Result, x: Int, y: Int, width: Int) -> UInt8 {
        result.pixels[(y * width + x) * 4 + 3]
    }

    @Test func backgroundBecomesTransparentAndIconStaysOpaque() {
        let pixels = image(width: 12, height: 4, background: (60, 70, 90), icon: (250, 250, 250), iconColumns: 4..<8)
        let result = IconBackground.remove(pixels: pixels, width: 12, height: 4)
        #expect(alpha(result, x: 0, y: 1, width: 12) == 0)
        #expect(alpha(result, x: 11, y: 1, width: 12) == 0)
        #expect(alpha(result, x: 5, y: 1, width: 12) == 255)
        #expect(result.isMonochrome)
    }

    @Test func colourIconKeepsItsColourAndIsNotTemplate() {
        let pixels = image(width: 12, height: 4, background: (60, 70, 90), icon: (240, 200, 20), iconColumns: 4..<8)
        let result = IconBackground.remove(pixels: pixels, width: 12, height: 4)
        let i = (1 * 12 + 5) * 4
        #expect(Array(result.pixels[i..<(i + 4)]) == [240, 200, 20, 255])
        #expect(!result.isMonochrome)
    }

    @Test func antialiasedEdgeIsUnblended() {
        // A pixel halfway between white icon and the background should come out ~50% white, not grey.
        var pixels = image(width: 12, height: 1, background: (40, 40, 40), icon: (255, 255, 255), iconColumns: 6..<8)
        let half = UInt8((255 + 40) / 2)
        pixels[5 * 4] = half; pixels[5 * 4 + 1] = half; pixels[5 * 4 + 2] = half
        let result = IconBackground.remove(pixels: pixels, width: 12, height: 1)
        let a = Double(result.pixels[5 * 4 + 3]) / 255
        let red = Double(result.pixels[5 * 4]) / max(a, 0.001)  // un-premultiply
        #expect(a > 0.5 && a < 1)
        #expect(red > 230)  // icon colour recovered (white), no grey halo
    }

    @Test func gradientBackgroundIsFollowedAcrossTheRow() {
        var pixels: [UInt8] = []
        for x in 0..<20 {
            let v = UInt8(40 + x * 5)  // background brightens left to right
            pixels += [v, v, v, 255]
        }
        let result = IconBackground.remove(pixels: pixels, width: 20, height: 1)
        #expect((0..<20).allSatisfy { alpha(result, x: $0, y: 0, width: 20) == 0 })
    }

    @Test func tooSmallOrMalformedInputIsReturnedUnchanged() {
        let tiny: [UInt8] = [1, 2, 3, 255, 4, 5, 6, 255]
        #expect(IconBackground.remove(pixels: tiny, width: 2, height: 1).pixels == tiny)
        #expect(IconBackground.remove(pixels: [1, 2, 3], width: 4, height: 1).pixels == [1, 2, 3])
    }
}
