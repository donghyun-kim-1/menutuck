import CoreGraphics
import Foundation

/// Finding menu bar items by name from the floating bar's search field.
public enum ItemSearch {
    public struct Candidate: Equatable, Sendable {
        public var id: String
        public var name: String
        public var ownerName: String
        public var bundleID: String?

        public init(id: String, name: String, ownerName: String, bundleID: String?) {
            self.id = id
            self.name = name
            self.ownerName = ownerName
            self.bundleID = bundleID
        }
    }

    /// IDs of the candidates matching `query`, best first; ties keep the given order.
    ///
    /// Matches the item name, then the app name, then the bundle ID: whole text, start, start of a
    /// word, anywhere. A query of Korean initial consonants only (ㅋㅋㅇㅌ) also matches by initials
    /// (카카오톡). Case, accents, spaces and Unicode composition are ignored.
    public static func rank(_ query: String, in candidates: [Candidate]) -> [String] {
        let needle = normalize(query)
        guard !needle.isEmpty else { return [] }
        let initialsOnly = needle.unicodeScalars.allSatisfy { initialConsonants.contains($0) }
        let scored = candidates.enumerated().compactMap { index, candidate -> (score: Int, index: Int, id: String)? in
            let fields: [(text: String, penalty: Int)] = [
                (candidate.name, 0), (candidate.ownerName, 5),
                (candidate.bundleID.map { $0.split(separator: ".").last.map(String.init) ?? $0 } ?? "", 30),
            ]
            let best = fields.compactMap { field in
                score(needle, in: field.text, initialsOnly: initialsOnly).map { $0 - field.penalty }
            }.max()
            return best.map { ($0, index, candidate.id) }
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }.map(\.id)
    }

    static func score(_ needle: String, in text: String, initialsOnly: Bool) -> Int? {
        let hay = normalize(text)
        guard !hay.isEmpty else { return nil }
        if hay == needle { return 100 }
        if hay.hasPrefix(needle) { return 80 }
        if wordStarts(of: text).contains(where: { $0.hasPrefix(needle) }) { return 65 }
        if hay.contains(needle) { return 45 }
        if initialsOnly {
            let initials = Self.initials(of: hay)
            if initials.hasPrefix(needle) { return 60 }
            if initials.contains(needle) { return 35 }
        }
        return nil
    }

    /// Lowercased, accent-free, precomposed, without spaces.
    static func normalize(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { !$0.isWhitespace }
    }

    /// The text from each word start on ("Edge Client" → ["edgeclient", "client"]); a word starts
    /// after a space or punctuation, or at a lower→upper case change ("UpNote" → "note").
    static func wordStarts(of text: String) -> [String] {
        let characters = Array(text.precomposedStringWithCanonicalMapping)
        var starts: [String] = []
        for index in characters.indices.dropFirst() {
            let previous = characters[index - 1], current = characters[index]
            let afterSeparator = !(previous.isLetter || previous.isNumber) && (current.isLetter || current.isNumber)
            let camel = previous.isLowercase && current.isUppercase
            if afterSeparator || camel { starts.append(normalize(String(characters[index...]))) }
        }
        return starts
    }

    private static let initialConsonantList = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".unicodeScalars)
    private static let initialConsonants = Set(initialConsonantList)

    /// Hangul syllables replaced by their initial consonant (카카오톡 → ㅋㅋㅇㅌ); other text kept.
    static func initials(of text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if (0xAC00...0xD7A3).contains(scalar.value) {
                result.append(initialConsonantList[Int(scalar.value - 0xAC00) / 588])
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }
}

/// Breaking a row of item buttons into lines that fit a width (narrow screens, many items).
public enum FlowRows {
    /// Indices of `widths` per line, in order. A single item wider than `maxWidth` gets its own line.
    public static func rows(widths: [CGFloat], spacing: CGFloat, maxWidth: CGFloat) -> [[Int]] {
        var rows: [[Int]] = []
        var current: [Int] = []
        var lineWidth: CGFloat = 0
        for (index, width) in widths.enumerated() {
            let needed = current.isEmpty ? width : lineWidth + spacing + width
            if !current.isEmpty, needed > maxWidth {
                rows.append(current)
                current = [index]
                lineWidth = width
            } else {
                current.append(index)
                lineWidth = needed
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }
}

/// Where the floating bar appears. AppKit screen coordinates (origin bottom-left).
public enum FloatingBarPlacement {
    /// Widest the bar's content may be on a screen: a margin on both sides, and no wider than
    /// `cap` so a long row stays readable.
    public static func maxContentWidth(visibleFrame: CGRect, cap: CGFloat = 720) -> CGFloat {
        max(120, min(visibleFrame.width - 32, cap))
    }

    /// The point the bar hangs from. Opened with the keyboard, it goes to the screen with the
    /// pointer: under the toggle when the toggle is on that screen, otherwise at that screen's
    /// top-right. Opened from the toggle, it hangs from the toggle.
    public static func anchor(toggle: CGPoint?, pointer: CGPoint, screens: [CGRect], visibleFrames: [CGRect],
                              preferPointerScreen: Bool) -> CGPoint {
        guard preferPointerScreen,
              let index = screens.firstIndex(where: { contains($0, pointer) })
        else { return toggle ?? pointer }
        if let toggle, contains(screens[index], toggle) { return toggle }
        let visible = visibleFrames.indices.contains(index) ? visibleFrames[index] : screens[index]
        return CGPoint(x: visible.maxX - 140, y: visible.maxY)
    }

    /// The panel frame: just under the menu bar, right edge a little right of the anchor, kept on
    /// screen.
    public static func frame(size: CGSize, anchor: CGPoint, visibleFrame: CGRect) -> CGRect {
        let top = visibleFrame.maxY - 6
        let x = min(max(anchor.x - size.width + 24, visibleFrame.minX + 8), visibleFrame.maxX - size.width - 8)
        return CGRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    /// Like `NSPointInRect` for screens: includes the top and right edges, where the menu bar and
    /// the pointer at the screen corner sit.
    public static func contains(_ rect: CGRect, _ point: CGPoint) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }
}
