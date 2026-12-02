import CoreGraphics
import Foundation

/// Identifies one menu bar item across scans and relaunches.
///
/// Frames are deliberately not part of the identity: an item that moves is still the same item.
public struct MenuBarItemKey: Hashable, Codable, Sendable {
    public var ownerBundleID: String?
    public var ownerName: String
    public var identifier: String?
    public var label: String?
    /// Position among this owner's items, left to right. Only used when nothing better exists.
    public var ordinal: Int

    public init(ownerBundleID: String?, ownerName: String, identifier: String?, label: String?, ordinal: Int) {
        self.ownerBundleID = ownerBundleID
        self.ownerName = ownerName
        self.identifier = identifier.nonBlank
        self.label = label.nonBlank.map(Self.normalizedLabel)
        self.ordinal = ordinal
    }

    /// Labels often carry live values ("CPU 26%", "370.9 GB free"). Digits are replaced with `#`
    /// so the same item keeps the same identity while its numbers change.
    public static func normalizedLabel(_ label: String) -> String {
        var result = ""
        var inNumber = false
        for character in label {
            if character.isNumber {
                if !inNumber { result.append("#") }
                inNumber = true
            } else {
                result.append(character)
                inNumber = false
            }
        }
        return result
    }

    public var owner: String { ownerBundleID.nonBlank ?? ownerName }

    public var stableID: String {
        if let identifier { return "\(owner)#id:\(identifier)" }
        if let label { return "\(owner)#label:\(label)" }
        return "\(owner)#n:\(ordinal)"
    }

    /// The first usable text out of the Accessibility naming attributes.
    public static func label(title: String?, description: String?, help: String?) -> String? {
        title.nonBlank ?? description.nonBlank ?? help.nonBlank
    }

    /// Stable IDs for a whole scan. Two items with identical identity get `~2`, `~3`, … suffixes
    /// in left-to-right order so every ID in a scan is unique.
    public static func uniqueStableIDs(_ keys: [MenuBarItemKey]) -> [String] {
        var seen: [String: Int] = [:]
        return keys.map { key in
            let base = key.stableID
            let count = (seen[base] ?? 0) + 1
            seen[base] = count
            return count == 1 ? base : "\(base)~\(count)"
        }
    }
}

/// Friendlier names for Apple's own menu extras, whose Accessibility identifiers look like
/// `com.apple.menuextra.wifi`.
public enum DisplayNameResolver {
    private static let appleExtras: [String: String] = [
        "wifi": "Wi-Fi",
        "airport": "Wi-Fi",
        "battery": "배터리",
        "bluetooth": "Bluetooth",
        "clock": "시계",
        "controlcenter": "제어 센터",
        "volume": "사운드",
        "sound": "사운드",
        "focusmodes": "집중 모드",
        "focus": "집중 모드",
        "siri": "Siri",
        "spotlight": "Spotlight",
        "airdrop": "AirDrop",
        "display": "디스플레이",
        "displays": "디스플레이",
        "screenmirroring": "화면 미러링",
        "nowplaying": "지금 재생 중",
        "textinput": "입력 소스",
        "inputmenu": "입력 소스",
        "user": "사용자 전환",
        "fastuserswitching": "사용자 전환",
        "timemachine": "Time Machine",
        "vpn": "VPN",
        "accessibility": "손쉬운 사용",
        "keyboardbrightness": "키보드 밝기",
        "weather": "날씨",
        "audiovideo": "오디오/비디오",
        "stagemanager": "스테이지 매니저",
    ]

    public static func displayName(identifier: String?, label: String?, ownerName: String) -> String {
        if let identifier = identifier.nonBlank?.lowercased() {
            let prefixes = ["com.apple.menuextra.", "com.apple.controlcenter.", "com.apple."]
            for prefix in prefixes where identifier.hasPrefix(prefix) {
                let suffix = String(identifier.dropFirst(prefix.count))
                if let name = appleExtras[suffix] { return name }
            }
        }
        if let label = label.nonBlank { return label }
        return ownerName
    }
}

/// An SF Symbol that stands for an Apple menu bar item, shown when there is no captured picture
/// (no Screen Recording permission, or the item has never been on screen). Third-party items fall
/// back to their app icon instead; their look cannot be known without a capture.
public enum SystemItemSymbol {
    private static let byExtraSuffix: [String: String] = [
        "wifi": "wifi", "airport": "wifi",
        "battery": "battery.100",
        "bluetooth": "antenna.radiowaves.left.and.right",
        "clock": "clock",
        "controlcenter": "switch.2",
        "volume": "speaker.wave.2", "sound": "speaker.wave.2",
        "display": "display", "displays": "display",
        "keyboard": "keyboard", "keyboardbrightness": "light.max",
        "textinput": "keyboard", "inputmenu": "keyboard",
        "screenmirroring": "rectangle.on.rectangle",
        "focusmodes": "moon", "focus": "moon",
        "siri": "waveform",
        "spotlight": "magnifyingglass",
        "nowplaying": "play.circle",
        "user": "person.crop.circle", "fastuserswitching": "person.crop.circle",
        "timemachine": "clock.arrow.circlepath",
        "vpn": "network",
        "accessibility": "accessibility",
        "weather": "cloud.sun",
        "airdrop": "dot.radiowaves.up.forward",
        "stagemanager": "rectangle.stack",
    ]

    private static let byBundle: [String: String] = [
        "com.apple.TextInputMenuAgent": "keyboard",
        "com.apple.Spotlight": "magnifyingglass",
        "com.apple.campo": "magnifyingglass",
        "com.apple.Siri": "waveform",
        "com.apple.weather.menu": "cloud.sun",
    ]

    public static func name(identifier: String?, ownerBundleID: String?) -> String? {
        if let id = identifier?.lowercased() {
            for prefix in ["com.apple.menuextra.", "com.apple.controlcenter."] where id.hasPrefix(prefix) {
                if let symbol = byExtraSuffix[String(id.dropFirst(prefix.count))] { return symbol }
            }
        }
        return ownerBundleID.flatMap { byBundle[$0] }
    }
}

extension Optional where Wrapped == String {
    /// nil for nil, empty or whitespace-only strings; otherwise the trimmed string.
    var nonBlank: String? {
        guard let trimmed = self?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
