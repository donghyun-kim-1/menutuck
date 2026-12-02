import Foundation
import Testing
@testable import MenuTuckCore

@Suite("Slow owner cooldown")
struct SlowOwnerCooldownTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test func fastAppsAreNeverSkipped() {
        var cooldown = SlowOwnerCooldown(threshold: 0.5, cooldown: 30)
        cooldown.record(pid: 10, duration: 0.1, at: t0)
        #expect(!cooldown.isCoolingDown(pid: 10, at: t0))
    }

    @Test func slowAppsAreSkippedForTheCooldown() {
        var cooldown = SlowOwnerCooldown(threshold: 0.5, cooldown: 30)
        cooldown.record(pid: 10, duration: 1.2, at: t0)
        #expect(cooldown.isCoolingDown(pid: 10, at: t0.addingTimeInterval(29)))
        #expect(!cooldown.isCoolingDown(pid: 10, at: t0.addingTimeInterval(30)))
    }

    @Test func aFastAnswerClearsTheCooldown() {
        var cooldown = SlowOwnerCooldown()
        cooldown.record(pid: 10, duration: 2, at: t0)
        cooldown.record(pid: 10, duration: 0.05, at: t0.addingTimeInterval(1))
        #expect(!cooldown.isCoolingDown(pid: 10, at: t0.addingTimeInterval(2)))
    }

    @Test func goneProcessesAreForgotten() {
        var cooldown = SlowOwnerCooldown()
        cooldown.record(pid: 10, duration: 2, at: t0)
        cooldown.record(pid: 11, duration: 2, at: t0)
        cooldown.retain(only: [11])
        #expect(cooldown.coolingDownCount == 1)
        #expect(!cooldown.isCoolingDown(pid: 10, at: t0))
    }
}

@Suite("Scan scope")
struct ScanScopeTests {
    let own: Int32 = 1

    @Test func fullScanSkipsBackgroundOnlyAppsUnlessKnown() {
        #expect(ScanScope.full.includes(pid: 5, isBackgroundOnly: false, knownItemPIDs: [], ownPID: own))
        #expect(!ScanScope.full.includes(pid: 5, isBackgroundOnly: true, knownItemPIDs: [], ownPID: own))
        #expect(ScanScope.full.includes(pid: 5, isBackgroundOnly: true, knownItemPIDs: [5], ownPID: own))
    }

    @Test func knownScanAsksOnlyKnownOwnersAndSelf() {
        #expect(ScanScope.known.includes(pid: 5, isBackgroundOnly: false, knownItemPIDs: [5], ownPID: own))
        #expect(!ScanScope.known.includes(pid: 6, isBackgroundOnly: false, knownItemPIDs: [5], ownPID: own))
        #expect(ScanScope.known.includes(pid: own, isBackgroundOnly: true, knownItemPIDs: [5], ownPID: own))
    }

    @Test func knownScanWithoutHistoryBehavesLikeFull() {
        #expect(ScanScope.known.includes(pid: 6, isBackgroundOnly: false, knownItemPIDs: [], ownPID: own))
        #expect(!ScanScope.known.includes(pid: 6, isBackgroundOnly: true, knownItemPIDs: [], ownPID: own))
    }
}

@Suite("Image refresh")
struct ImageRefreshPolicyTests {
    let now = Date(timeIntervalSinceReferenceDate: 5_000)

    @Test func missingOrOldImagesAreCaptured() {
        #expect(ImageRefreshPolicy.needsCapture(lastCapturedAt: nil, now: now))
        #expect(ImageRefreshPolicy.needsCapture(lastCapturedAt: now.addingTimeInterval(-ImageRefreshPolicy.maxAge), now: now))
    }

    @Test func freshImagesAreKept() {
        #expect(!ImageRefreshPolicy.needsCapture(lastCapturedAt: now.addingTimeInterval(-30), now: now))
    }
}
