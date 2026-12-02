/// A global keyboard shortcut: a virtual key code plus modifiers.
public struct KeyCombo: Hashable, Codable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Codable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)

        // Carbon (HIToolbox Events.h) modifier masks used by RegisterEventHotKey.
        static let carbonCommand: UInt32 = 0x0100
        static let carbonShift: UInt32 = 0x0200
        static let carbonOption: UInt32 = 0x0800
        static let carbonControl: UInt32 = 0x1000

        // NSEvent.ModifierFlags raw values, so this module does not import AppKit.
        static let eventShift: UInt = 1 << 17
        static let eventControl: UInt = 1 << 18
        static let eventOption: UInt = 1 << 19
        static let eventCommand: UInt = 1 << 20

        public var carbonFlags: UInt32 {
            var flags: UInt32 = 0
            if contains(.command) { flags |= Self.carbonCommand }
            if contains(.shift) { flags |= Self.carbonShift }
            if contains(.option) { flags |= Self.carbonOption }
            if contains(.control) { flags |= Self.carbonControl }
            return flags
        }

        public init(eventModifierFlags raw: UInt) {
            var result: Modifiers = []
            if raw & Self.eventCommand != 0 { result.insert(.command) }
            if raw & Self.eventShift != 0 { result.insert(.shift) }
            if raw & Self.eventOption != 0 { result.insert(.option) }
            if raw & Self.eventControl != 0 { result.insert(.control) }
            self = result
        }

        /// Apple's conventional order: ⌃⌥⇧⌘.
        public var symbols: String {
            (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
                + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
        }
    }

    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var displayString: String { modifiers.symbols + KeyCombo.keyName(for: keyCode) }

    /// A global shortcut needs ⌃, ⌥ or ⌘ unless it is a function key; otherwise it would
    /// swallow ordinary typing.
    public var isValidGlobalShortcut: Bool {
        if KeyCombo.functionKeyCodes.contains(keyCode) { return true }
        return !modifiers.intersection([.control, .option, .command]).isEmpty
    }

    static let functionKeyCodes: Set<UInt16> = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]

    /// Names for ANSI virtual key codes (HIToolbox kVK_* values).
    static let keyNames: [UInt16: String] = [
        0x00: "A", 0x0B: "B", 0x08: "C", 0x02: "D", 0x0E: "E", 0x03: "F", 0x05: "G", 0x04: "H",
        0x22: "I", 0x26: "J", 0x28: "K", 0x25: "L", 0x2E: "M", 0x2D: "N", 0x1F: "O", 0x23: "P",
        0x0C: "Q", 0x0F: "R", 0x01: "S", 0x11: "T", 0x20: "U", 0x09: "V", 0x0D: "W", 0x07: "X",
        0x10: "Y", 0x06: "Z",
        0x1D: "0", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1A: "7",
        0x1C: "8", 0x19: "9",
        0x18: "=", 0x1B: "-", 0x1E: "]", 0x21: "[", 0x27: "'", 0x29: ";", 0x2A: "\\", 0x2B: ",",
        0x2C: "/", 0x2F: ".", 0x32: "`",
        0x24: "↩", 0x30: "⇥", 0x31: "Space", 0x33: "⌫", 0x35: "⎋",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7",
        0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
    ]

    public static func keyName(for keyCode: UInt16) -> String {
        keyNames[keyCode] ?? "Key \(keyCode)"
    }
}
