import Testing
@testable import TapboardCore

@Suite("Scrubbing through the clipboard or the windows")
struct HistoryScrubTests {
    @Test("It starts on \"nothing\": lifting without moving pastes nothing")
    func startsOnNothing() {
        let scrub = HistoryScrub(count: 3)
        #expect(scrub.position == 0)
        #expect(scrub.chosen == nil)
    }

    @Test("One detent forward is the newest item")
    func forwardChoosesNewest() {
        var scrub = HistoryScrub(count: 3)
        var moved = scrub.move(by: 1)
        #expect(moved)
        #expect(scrub.chosen == 0)
        moved = scrub.move(by: 2)
        #expect(moved)
        #expect(scrub.chosen == 2)
    }

    @Test("Sliding back to the top lets go of every item")
    func backToNothing() {
        var scrub = HistoryScrub(count: 3)
        _ = scrub.move(by: 2)
        let moved = scrub.move(by: -2)
        #expect(moved)
        #expect(scrub.chosen == nil)
    }

    @Test("Both ends stop: no wrap-around, and the move reports the end stop")
    func endStops() {
        var scrub = HistoryScrub(count: 2)
        var moved = scrub.move(by: -1)
        #expect(!moved)
        #expect(scrub.position == 0)
        moved = scrub.move(by: 5)
        #expect(moved)
        #expect(scrub.chosen == 1)
        moved = scrub.move(by: 1)
        #expect(!moved)
        #expect(scrub.chosen == 1)
    }
}
