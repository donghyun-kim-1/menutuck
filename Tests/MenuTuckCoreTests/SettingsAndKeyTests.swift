import Foundation
import Testing
@testable import MenuTuckCore

final class MemoryStore: KeyValueStore {
    var values: [String: Any] = [:]
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@Suite("Settings")
struct SettingsTests {
    @Test func defaultsWhenNothingStored() {
        #expect(SettingsStore(store: MemoryStore()).load() == MenuTuckSettings())
    }

    @Test func roundTrip() {
        let store = SettingsStore(store: MemoryStore())
        var settings = MenuTuckSettings()
        settings.autoHideDelay = 30
        settings.toggleOpensFloatingBar = true
        settings.toggleHotKey = KeyCombo(keyCode: 0x01, modifiers: [.command, .shift])
        store.save(settings)
        #expect(store.load() == settings)
    }

    @Test func clearedShortcutStaysCleared() {
        let store = SettingsStore(store: MemoryStore())
        var settings = MenuTuckSettings()
        settings.floatingBarHotKey = nil
        store.save(settings)
        #expect(store.load().floatingBarHotKey == nil)
        #expect(store.load().toggleHotKey == MenuTuckSettings().toggleHotKey)
    }

    @Test func toleratesMissingUnknownAndOutOfRangeValues() throws {
        let json = #"{"autoHideDelay": 9999, "futureOption": true, "captureItemImages": false}"#
        let settings = try JSONDecoder().decode(MenuTuckSettings.self, from: Data(json.utf8))
        #expect(settings.autoHideDelay == MenuTuckSettings.autoHideDelayRange.upperBound)
        #expect(settings.captureItemImages == false)
        #expect(settings.alwaysHiddenSectionEnabled == MenuTuckSettings().alwaysHiddenSectionEnabled)
        #expect(settings.toggleHotKey == MenuTuckSettings().toggleHotKey)
        #expect(settings.clockOpensNotificationCenter)  // settings from before the option: on
    }

    @Test func clockOptionRoundTrip() {
        let store = SettingsStore(store: MemoryStore())
        var settings = MenuTuckSettings()
        #expect(settings.clockOpensNotificationCenter)
        settings.clockOpensNotificationCenter = false
        store.save(settings)
        #expect(store.load().clockOpensNotificationCenter == false)
    }

    @Test func corruptDataFallsBackToDefaults() {
        let memory = MemoryStore()
        memory.set(Data("not json".utf8), forKey: SettingsStore.key)
        #expect(SettingsStore(store: memory).load() == MenuTuckSettings())
    }
}

@Suite("Key combos")
struct KeyComboTests {
    @Test func displayOrderFollowsApple() {
        let combo = KeyCombo(keyCode: 0x2E, modifiers: [.command, .shift, .option, .control])
        #expect(combo.displayString == "⌃⌥⇧⌘M")
        #expect(KeyCombo(keyCode: 0x31, modifiers: [.option]).displayString == "⌥Space")
        #expect(KeyCombo.keyName(for: 0xFF) == "Key 255")
    }

    @Test func carbonFlags() {
        #expect(KeyCombo.Modifiers([.command]).carbonFlags == 0x0100)
        #expect(KeyCombo.Modifiers([.control, .option, .command]).carbonFlags == 0x1900)
        #expect(KeyCombo.Modifiers([]).carbonFlags == 0)
    }

    @Test func fromEventFlags() {
        // command | option | caps-lock (ignored)
        let raw: UInt = (1 << 20) | (1 << 19) | (1 << 16)
        #expect(KeyCombo.Modifiers(eventModifierFlags: raw) == [.command, .option])
    }

    @Test func globalShortcutValidity() {
        #expect(KeyCombo(keyCode: 0x00, modifiers: [.command]).isValidGlobalShortcut)
        #expect(!KeyCombo(keyCode: 0x00, modifiers: []).isValidGlobalShortcut)
        #expect(!KeyCombo(keyCode: 0x00, modifiers: [.shift]).isValidGlobalShortcut)
        #expect(KeyCombo(keyCode: 0x7A, modifiers: []).isValidGlobalShortcut)  // F1
    }
}
