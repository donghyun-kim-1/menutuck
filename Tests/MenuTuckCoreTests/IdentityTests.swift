import CoreGraphics
import Testing
@testable import MenuTuckCore

@Suite("Item identity")
struct IdentityTests {
    @Test func identifierWinsOverLabel() {
        let key = MenuBarItemKey(ownerBundleID: "com.apple.controlcenter", ownerName: "Control Center",
                                 identifier: "com.apple.menuextra.wifi", label: "Wi-Fi", ordinal: 3)
        #expect(key.stableID == "com.apple.controlcenter#id:com.apple.menuextra.wifi")
    }

    @Test func labelThenOrdinalFallback() {
        let labelled = MenuBarItemKey(ownerBundleID: "a.b", ownerName: "B", identifier: "  ", label: "Sync", ordinal: 0)
        #expect(labelled.stableID == "a.b#label:Sync")
        let bare = MenuBarItemKey(ownerBundleID: nil, ownerName: "Tool", identifier: nil, label: nil, ordinal: 2)
        #expect(bare.stableID == "Tool#n:2")
    }

    @Test func blankBundleIDFallsBackToName() {
        let key = MenuBarItemKey(ownerBundleID: "", ownerName: "Helper", identifier: nil, label: "x", ordinal: 0)
        #expect(key.owner == "Helper")
    }

    @Test func labelPrefersTitleThenDescriptionThenHelp() {
        #expect(MenuBarItemKey.label(title: "T", description: "D", help: "H") == "T")
        #expect(MenuBarItemKey.label(title: " ", description: "D", help: "H") == "D")
        #expect(MenuBarItemKey.label(title: nil, description: nil, help: "H") == "H")
        #expect(MenuBarItemKey.label(title: nil, description: "", help: nil) == nil)
    }

    @Test func duplicateIdentitiesGetSuffixes() {
        let key = MenuBarItemKey(ownerBundleID: "x", ownerName: "X", identifier: nil, label: "Same", ordinal: 0)
        let other = MenuBarItemKey(ownerBundleID: "y", ownerName: "Y", identifier: nil, label: "Same", ordinal: 0)
        #expect(MenuBarItemKey.uniqueStableIDs([key, other, key, key]) ==
            ["x#label:Same", "y#label:Same", "x#label:Same~2", "x#label:Same~3"])
    }

    @Test func appleExtrasGetFriendlyNames() {
        #expect(DisplayNameResolver.displayName(identifier: "com.apple.menuextra.wifi", label: "wifi", ownerName: "CC") == "Wi-Fi")
        #expect(DisplayNameResolver.displayName(identifier: "com.apple.menuextra.Battery", label: nil, ownerName: "CC") == "배터리")
    }

    @Test func systemItemsHaveSymbols() {
        #expect(SystemItemSymbol.name(identifier: "com.apple.menuextra.wifi", ownerBundleID: "com.apple.MenuBarAgent") == "wifi")
        #expect(SystemItemSymbol.name(identifier: "com.apple.menuextra.Battery", ownerBundleID: nil) == "battery.100")
        #expect(SystemItemSymbol.name(identifier: nil, ownerBundleID: "com.apple.TextInputMenuAgent") == "keyboard")
        #expect(SystemItemSymbol.name(identifier: "com.vendor.thing", ownerBundleID: "com.vendor.app") == nil)
        #expect(SystemItemSymbol.name(identifier: "com.apple.menuextra.unknown", ownerBundleID: nil) == nil)
    }

    @Test func otherItemsUseLabelThenOwner() {
        #expect(DisplayNameResolver.displayName(identifier: "com.vendor.item", label: "Dropbox", ownerName: "Dropbox Helper") == "Dropbox")
        #expect(DisplayNameResolver.displayName(identifier: nil, label: nil, ownerName: "Owner") == "Owner")
        #expect(DisplayNameResolver.displayName(identifier: "com.apple.menuextra.unknownthing", label: "Thing", ownerName: "O") == "Thing")
    }
}
