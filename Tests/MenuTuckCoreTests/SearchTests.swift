import CoreGraphics
import Foundation
import Testing
@testable import MenuTuckCore

@Suite("Item search")
struct ItemSearchTests {
    private let items: [ItemSearch.Candidate] = [
        .init(id: "kakao", name: "카카오톡", ownerName: "카카오톡", bundleID: "com.kakao.KakaoTalkMac"),
        .init(id: "upnote", name: "UpNote", ownerName: "UpNote", bundleID: "com.getupnote.desktop"),
        .init(id: "edge", name: "BIG-IP Edge Client", ownerName: "BIG-IP Edge Client", bundleID: "com.f5networks.EdgeClient"),
        .init(id: "gp", name: "연결되지 않음", ownerName: "GlobalProtect", bundleID: "com.paloaltonetworks.GlobalProtect.client"),
        .init(id: "chatgpt", name: "ChatGPT", ownerName: "ChatGPT", bundleID: "com.openai.chat"),
        .init(id: "notes", name: "Notes Helper", ownerName: "Notes", bundleID: "com.example.notes"),
    ]

    @Test func emptyQueryFindsNothing() {
        #expect(ItemSearch.rank("  ", in: items).isEmpty)
    }

    @Test func prefixIgnoresCase() {
        #expect(ItemSearch.rank("chat", in: items).first == "chatgpt")
        #expect(ItemSearch.rank("UPN", in: items) == ["upnote"])
    }

    @Test func prefixBeatsWordStartBeatsContains() {
        // "note": prefix of "Notes Helper", word start of "UpNote".
        #expect(ItemSearch.rank("note", in: items) == ["notes", "upnote"])
    }

    @Test func wordStartAndSpacesIgnored() {
        #expect(ItemSearch.rank("edge", in: items).first == "edge")
        #expect(ItemSearch.rank("edgecli", in: items).first == "edge")
        #expect(ItemSearch.rank("edge cli", in: items).first == "edge")
    }

    @Test func appNameMatchesWhenTheItemNameDoesNot() {
        #expect(ItemSearch.rank("global", in: items) == ["gp"])
    }

    @Test func koreanSyllablesAndDecomposedText() {
        #expect(ItemSearch.rank("카카", in: items) == ["kakao"])
        let decomposed = "카카오톡".decomposedStringWithCanonicalMapping
        #expect(ItemSearch.rank(decomposed, in: items) == ["kakao"])
        #expect(ItemSearch.rank("연결", in: items) == ["gp"])
    }

    @Test func koreanInitials() {
        #expect(ItemSearch.initials(of: "카카오톡") == "ㅋㅋㅇㅌ")
        #expect(ItemSearch.rank("ㅋㅋㅇ", in: items) == ["kakao"])
        #expect(ItemSearch.rank("ㅇㄱ", in: items) == ["gp"])
        // Initials are not used for a mixed query.
        #expect(ItemSearch.rank("카ㅋ", in: items).isEmpty)
    }

    @Test func bundleIDAsLastResort() {
        #expect(ItemSearch.rank("kakaotalk", in: items) == ["kakao"])
        #expect(ItemSearch.rank("zzz", in: items).isEmpty)
    }
}

@Suite("Flow rows")
struct FlowRowsTests {
    @Test func everythingFitsOnOneLine() {
        #expect(FlowRows.rows(widths: [30, 30, 30], spacing: 1, maxWidth: 100) == [[0, 1, 2]])
    }

    @Test func breaksWhenTheNextItemWouldOverflow() {
        #expect(FlowRows.rows(widths: [30, 30, 30, 30], spacing: 2, maxWidth: 64) == [[0, 1], [2, 3]])
        #expect(FlowRows.rows(widths: [30, 30, 30], spacing: 2, maxWidth: 61) == [[0], [1], [2]])
    }

    @Test func oversizedItemGetsItsOwnLine() {
        #expect(FlowRows.rows(widths: [200, 10, 10], spacing: 1, maxWidth: 100) == [[0], [1, 2]])
        #expect(FlowRows.rows(widths: [], spacing: 1, maxWidth: 100).isEmpty)
    }
}

@Suite("Floating bar placement")
struct FloatingBarPlacementTests {
    private let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    private let leftVisible = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
    private let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let mainVisible = CGRect(x: 0, y: 0, width: 1512, height: 944)
    private let toggle = CGPoint(x: 1100, y: 950)

    @Test func toggleOpenedHangsFromTheToggle() {
        let anchor = FloatingBarPlacement.anchor(toggle: toggle, pointer: CGPoint(x: -500, y: 500), screens: [main, left],
                                                 visibleFrames: [mainVisible, leftVisible], preferPointerScreen: false)
        #expect(anchor == toggle)
    }

    @Test func keyboardOpenedGoesToThePointerScreen() {
        let anchor = FloatingBarPlacement.anchor(toggle: toggle, pointer: CGPoint(x: -500, y: 500), screens: [main, left],
                                                 visibleFrames: [mainVisible, leftVisible], preferPointerScreen: true)
        #expect(anchor == CGPoint(x: -140, y: 1055))
    }

    @Test func keyboardOpenedOnTheToggleScreenUsesTheToggle() {
        let anchor = FloatingBarPlacement.anchor(toggle: toggle, pointer: CGPoint(x: 300, y: 300), screens: [main, left],
                                                 visibleFrames: [mainVisible, leftVisible], preferPointerScreen: true)
        #expect(anchor == toggle)
    }

    @Test func frameStaysOnScreen() {
        let frame = FloatingBarPlacement.frame(size: CGSize(width: 300, height: 36), anchor: CGPoint(x: 1500, y: 950),
                                               visibleFrame: mainVisible)
        #expect(frame.maxX <= mainVisible.maxX - 8)
        #expect(frame.maxY == mainVisible.maxY - 6)
        let leftEdge = FloatingBarPlacement.frame(size: CGSize(width: 300, height: 36), anchor: CGPoint(x: 10, y: 950),
                                                  visibleFrame: mainVisible)
        #expect(leftEdge.minX == 8)
    }

    @Test func maxWidthLeavesMarginsAndIsCapped() {
        #expect(FloatingBarPlacement.maxContentWidth(visibleFrame: CGRect(x: 0, y: 0, width: 600, height: 400)) == 568)
        #expect(FloatingBarPlacement.maxContentWidth(visibleFrame: mainVisible) == 720)
    }
}
