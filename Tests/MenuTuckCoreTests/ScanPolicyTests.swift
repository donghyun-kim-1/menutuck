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

@Suite("Capture check")
struct CaptureCheckTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    private func pixels(_ count: Int, _ value: UInt8, alpha: UInt8 = 255) -> [UInt8] {
        (0..<count).flatMap { _ in [value, value, value, alpha] }
    }

    @Test func waitsUntilTheBarHasSettled() {
        #expect(CaptureCheck.readiness(changes: [nil, nil], now: t0) == .ready)
        let soon = CaptureCheck.readiness(changes: [t0.addingTimeInterval(-0.4), nil], now: t0)
        guard case .wait(let remaining) = soon else { Issue.record("expected wait"); return }
        #expect(abs(remaining - (CaptureCheck.quietPeriod - 0.4)) < 0.001)
        // The latest change counts.
        let both = [t0.addingTimeInterval(-5), t0.addingTimeInterval(-0.1)]
        #expect(CaptureCheck.readiness(changes: both, now: t0) != .ready)
        #expect(CaptureCheck.readiness(changes: [t0.addingTimeInterval(-CaptureCheck.quietPeriod)], now: t0) == .ready)
    }

    @Test func stillPicturesPassMovingOnesDoNot() {
        let a = pixels(100, 40)
        #expect(CaptureCheck.isStill(a, a))
        var oneOff = a
        oneOff[0] = 200  // 1 % of pixels changed
        #expect(CaptureCheck.isStill(a, oneOff))
        var smeared = a
        for i in 0..<30 { smeared[i * 4] = 220 }  // 30 % changed
        #expect(!CaptureCheck.isStill(a, smeared))
        #expect(!CaptureCheck.isStill(a, Array(a.dropLast(4))))
    }

    @Test func emptyPicturesAreRejected() {
        #expect(!CaptureCheck.hasContent(pixels(100, 0, alpha: 0)))
        var icon = pixels(100, 0, alpha: 0)
        for i in 0..<10 { icon[i * 4 + 3] = 255 }
        #expect(CaptureCheck.hasContent(icon))
    }

    @Test func framesMustMatch() {
        let frame = CGRect(x: 100, y: 0, width: 30, height: 24)
        #expect(CaptureCheck.isSameFrame(frame, frame.offsetBy(dx: 0.5, dy: 0)))
        #expect(!CaptureCheck.isSameFrame(frame, frame.offsetBy(dx: -40, dy: 0)))
        #expect(!CaptureCheck.isSameFrame(frame, CGRect(x: 100, y: 0, width: 60, height: 24)))
    }
}
