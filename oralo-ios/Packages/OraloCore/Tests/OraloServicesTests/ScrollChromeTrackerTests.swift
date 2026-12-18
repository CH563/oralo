import Testing
@testable import OraloServices

struct ScrollChromeTrackerTests {
    @Test func longDragsEmitOnlyOncePerDirectionAndResetOnANewGesture() {
        var tracker = ScrollChromeTracker()
        tracker.begin()
        let offsets = Array(1...350) + Array((0..<350).reversed()) + [-1, -2, -3]
        let intents = offsets.compactMap { offset in
            tracker.update(translation: -Double(offset), offset: Double(offset), limit: 350)
        }
        #expect(intents == [.collapse, .expand])
        tracker.begin()
        #expect(tracker.update(translation: 40, offset: 80, limit: 350) == .expand)
    }

    @Test func deliberateTravelCollapsesAndReverseTravelReveals() {
        var tracker = ScrollChromeTracker()
        tracker.begin()
        #expect(tracker.update(translation: -12, offset: 12, limit: 900) == nil)
        #expect(tracker.update(translation: -35, offset: 35, limit: 900) == .collapse)
        #expect(tracker.update(translation: -30, offset: 30, limit: 900) == nil)
        #expect(tracker.update(translation: -10, offset: 10, limit: 900) == .expand)
    }

    @Test func layoutAndKeyboardOffsetChangesDoNotCountAsFingerTravel() {
        var tracker = ScrollChromeTracker()
        tracker.begin()
        #expect(tracker.update(translation: -30, offset: 100, limit: 900) == .collapse)
        #expect(tracker.update(translation: -30, offset: 0, limit: 700) == nil)
        #expect(tracker.update(translation: -30, offset: 500, limit: 1100) == nil)
        #expect(tracker.update(translation: -30, offset: 100, limit: 900) == nil)
    }

    @Test func shortContentAndBottomBounceDoNotCollapseControls() {
        var tracker = ScrollChromeTracker()
        tracker.begin()
        #expect(tracker.update(translation: -50, offset: 0, limit: 0) == nil)
        tracker.begin()
        #expect(tracker.update(translation: -50, offset: 950, limit: 900) == nil)
        tracker.begin()
        #expect(tracker.update(translation: 15, offset: -15, limit: 900) == .expand)
    }

    @Test func tinyDirectionChangesAndNewGesturesDoNotAccumulate() {
        var tracker = ScrollChromeTracker()
        tracker.begin()
        for value in [-8.0, -2, -10, -3, -12] {
            #expect(tracker.update(translation: value, offset: 200, limit: 900) == nil)
        }
        tracker.begin()
        #expect(tracker.update(translation: -20, offset: 220, limit: 900) == nil)
        #expect(tracker.update(translation: -40, offset: 240, limit: 900) == .collapse)
    }
}
