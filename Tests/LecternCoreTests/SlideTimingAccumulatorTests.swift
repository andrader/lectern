import Foundation
import Testing
import LecternCore

struct SlideTimingAccumulatorTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 5_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    @Test func idleRecordsNothing() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.pageChanged(to: 1, slideStart: 1, at: at(10))
        #expect(acc.entries(at: at(100)).isEmpty)
        #expect(acc.currentSlideSeconds(at: at(100)) == 0)
        #expect(acc.pageSeconds(at: at(100)).isEmpty)
    }

    @Test func countsWhileRunningAndFreezesOnPause() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.start(at: at(5))
        #expect(acc.currentSlideSeconds(at: at(12)) == 7)
        acc.pause(at: at(15))
        #expect(acc.seconds(forSlideStart: 0, at: at(500)) == 10)
        #expect(acc.visits(forSlideStart: 0) == 1)
    }

    @Test func resumeOnSameSlideIsNotANewVisit() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.start(at: at(0))
        acc.pause(at: at(10))
        acc.start(at: at(100))
        acc.pause(at: at(105))
        #expect(acc.seconds(forSlideStart: 0, at: at(200)) == 15)
        #expect(acc.visits(forSlideStart: 0) == 1)
    }

    @Test func resetClearsEverythingAndStopsCounting() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.start(at: at(0))
        acc.pageChanged(to: 1, slideStart: 1, at: at(10))
        acc.reset()
        #expect(acc.entries(at: at(50)).isEmpty)
        #expect(!acc.isCounting)
        acc.start(at: at(60))
        acc.pause(at: at(63))
        #expect(acc.seconds(forSlideStart: 1, at: at(70)) == 3)
        #expect(acc.visits(forSlideStart: 1) == 1)
        #expect(acc.seconds(forSlideStart: 0, at: at(70)) == 0)
    }

    @Test func overlayPagesGroupBySlideButSplitPerPage() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 2, slideStart: 2, at: at(0))
        acc.start(at: at(0))
        acc.pageChanged(to: 3, slideStart: 2, at: at(4))
        acc.pageChanged(to: 4, slideStart: 2, at: at(10))
        acc.pause(at: at(11))
        #expect(acc.seconds(forSlideStart: 2, at: at(20)) == 11)
        #expect(acc.visits(forSlideStart: 2) == 1)
        #expect(acc.seconds(forPage: 2, at: at(20)) == 4)
        #expect(acc.seconds(forPage: 3, at: at(20)) == 6)
        #expect(acc.seconds(forPage: 4, at: at(20)) == 1)
        #expect(acc.pageSeconds(at: at(20)) == [2: 4, 3: 6, 4: 1])
    }

    @Test func revisitsCountAsNewVisits() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.start(at: at(0))
        acc.pageChanged(to: 1, slideStart: 1, at: at(5))
        acc.pageChanged(to: 0, slideStart: 0, at: at(8))
        acc.pause(at: at(10))
        #expect(acc.visits(forSlideStart: 0) == 2)
        #expect(acc.visits(forSlideStart: 1) == 1)
        #expect(acc.seconds(forSlideStart: 0, at: at(20)) == 7)
        #expect(acc.seconds(forSlideStart: 1, at: at(20)) == 3)
    }

    @Test func navigationWhilePausedCountsNothingUntilResume() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.start(at: at(0))
        acc.pause(at: at(5))
        acc.pageChanged(to: 1, slideStart: 1, at: at(20))
        acc.pageChanged(to: 2, slideStart: 2, at: at(30))
        #expect(acc.visits(forSlideStart: 1) == 0)
        #expect(acc.visits(forSlideStart: 2) == 0)
        acc.start(at: at(40))
        #expect(acc.visits(forSlideStart: 2) == 1)
        acc.pause(at: at(46))
        #expect(acc.seconds(forSlideStart: 2, at: at(60)) == 6)
        #expect(acc.seconds(forSlideStart: 0, at: at(60)) == 5)
        #expect(acc.entries(at: at(60)).map(\.slideStart) == [0, 2])
    }

    @Test func pausedNavigationBackToTheLastRunSlideIsNotANewVisit() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.start(at: at(0))
        acc.pause(at: at(5))
        acc.pageChanged(to: 1, slideStart: 1, at: at(6))
        acc.pageChanged(to: 0, slideStart: 0, at: at(7))
        acc.start(at: at(8))
        #expect(acc.visits(forSlideStart: 0) == 1)
    }

    @Test func clockGoingBackwardsNeverGoesNegative() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(100))
        acc.start(at: at(100))
        acc.pageChanged(to: 1, slideStart: 1, at: at(50))  // clock jumped back: counts 0, re-anchors
        #expect(acc.seconds(forSlideStart: 0, at: at(50)) == 0)
        #expect(acc.seconds(forSlideStart: 1, at: at(40)) == 0)  // reading before the anchor is 0 too
        acc.pause(at: at(53))
        #expect(acc.seconds(forSlideStart: 1, at: at(60)) == 3)
        #expect(acc.entries(at: at(60)).allSatisfy { $0.seconds >= 0 })
    }

    @Test func clockGoingBackwardsAcrossAPauseCountsNothingNegative() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(100))
        acc.start(at: at(100))
        acc.pause(at: at(110))
        acc.start(at: at(50))  // resumes with the clock earlier than the pause
        acc.pause(at: at(55))
        #expect(acc.seconds(forSlideStart: 0, at: at(60)) == 15)
        acc.start(at: at(30))
        acc.pause(at: at(20))  // pause before the resume instant
        #expect(acc.seconds(forSlideStart: 0, at: at(10)) == 15)
        #expect(acc.seconds(forPage: 0, at: at(10)) == 15)
    }

    @Test func revisitCountingRestartsAfterReset() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.start(at: at(0))
        acc.pageChanged(to: 1, slideStart: 1, at: at(2))
        acc.pageChanged(to: 0, slideStart: 0, at: at(4))
        #expect(acc.visits(forSlideStart: 0) == 2)
        acc.reset()
        acc.start(at: at(10))  // still on slide 0
        #expect(acc.visits(forSlideStart: 0) == 1)
        acc.pageChanged(to: 1, slideStart: 1, at: at(12))
        acc.pageChanged(to: 0, slideStart: 0, at: at(13))
        #expect(acc.visits(forSlideStart: 0) == 2)
        #expect(acc.visits(forSlideStart: 1) == 1)
    }

    @Test func entriesIncludeVisitedSlideWithZeroSeconds() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 4, slideStart: 4, at: at(0))
        acc.start(at: at(0))
        #expect(acc.entries(at: at(0)) == [.init(slideStart: 4, seconds: 0, visits: 1)])
    }

    @Test func startWhileRunningAndPauseWhileIdleAreNoOps() {
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.pause(at: at(5))
        acc.start(at: at(10))
        acc.start(at: at(20))
        acc.pause(at: at(25))
        #expect(acc.seconds(forSlideStart: 0, at: at(30)) == 15)
        #expect(acc.visits(forSlideStart: 0) == 1)
    }
}
