import Foundation
import Testing
@testable import MenuTuckCore

@Suite("Trigger debouncer")
struct TriggerDebouncerTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 500)

    @Test func allowsFirstTrigger() {
        #expect(TriggerDebouncer().allows(at: t0))
    }

    @Test func blocksWithinIntervalAfterChange() {
        var debouncer = TriggerDebouncer(interval: 0.6)
        debouncer.recordChange(at: t0)
        #expect(!debouncer.allows(at: t0.addingTimeInterval(0.3)))
        #expect(debouncer.allows(at: t0.addingTimeInterval(0.6)))
        #expect(debouncer.allows(at: t0.addingTimeInterval(2)))
    }
}
