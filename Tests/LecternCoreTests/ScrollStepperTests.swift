import Testing

@testable import LecternCore

@Suite struct ScrollStepperTests {
    private func wheel(_ dy: Double, dx: Double = 0) -> ScrollSample {
        ScrollSample(deltaX: dx, deltaY: dy)
    }

    private func touch(_ dy: Double, dx: Double = 0, _ phase: ScrollPhase = .changed) -> ScrollSample {
        ScrollSample(deltaX: dx, deltaY: dy, phase: phase)
    }

    private func momentum(_ dy: Double, _ phase: ScrollPhase = .changed) -> ScrollSample {
        ScrollSample(deltaX: 0, deltaY: dy, momentum: phase)
    }

    // MARK: Discrete mouse wheel

    @Test func eachWheelNotchIsOnePage() {
        var stepper = ScrollStepper()
        #expect(stepper.feed(wheel(-1)) == .next)
        #expect(stepper.feed(wheel(-1)) == .next)
        #expect(stepper.feed(wheel(1)) == .previous)
        #expect(stepper.feed(wheel(3)) == .previous)  // a fast notch is still one page
    }

    @Test func wheelIgnoresZeroAndHorizontalDominantNotches() {
        var stepper = ScrollStepper()
        #expect(stepper.feed(wheel(0)) == nil)
        #expect(stepper.feed(wheel(0, dx: 2)) == nil)
        #expect(stepper.feed(wheel(-1, dx: 3)) == nil)
        #expect(stepper.feed(wheel(-3, dx: 1)) == .next)
    }

    // MARK: Trackpad gesture

    @Test func gestureStepsOnceWhenTheThresholdIsPassed() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-4, .began)) == nil)
        #expect(stepper.feed(touch(-10)) == nil)
        #expect(stepper.feed(touch(-10)) == nil)  // 24 so far
        #expect(stepper.feed(touch(-10)) == .next)  // 34: passed
        #expect(stepper.feed(touch(-40)) == nil)  // the rest of the gesture is ignored
        #expect(stepper.feed(touch(-40)) == nil)
        #expect(stepper.feed(touch(0, .ended)) == nil)
    }

    @Test func gestureDirectionFollowsTheAccumulatedDelta() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(12, .began)) == nil)
        #expect(stepper.feed(touch(25)) == .previous)
    }

    @Test func gestureBelowTheThresholdDoesNothingAndResets() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-10, .began)) == nil)
        #expect(stepper.feed(touch(-10)) == nil)
        #expect(stepper.feed(touch(0, .ended)) == nil)
        // The next gesture starts from zero: 10 + 10 earlier must not count.
        #expect(stepper.feed(touch(-15, .began)) == nil)
        #expect(stepper.feed(touch(-10)) == nil)
        #expect(stepper.feed(touch(-10)) == .next)
    }

    @Test func oppositeDeltasInOneGestureCancelOut() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-20, .began)) == nil)
        #expect(stepper.feed(touch(15)) == nil)
        #expect(stepper.feed(touch(-20)) == nil)  // net -25
        #expect(stepper.feed(touch(-10)) == .next)
    }

    @Test func horizontalDominantGestureIsIgnoredEntirely() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-10, dx: 40, .began)) == nil)
        #expect(stepper.feed(touch(-25, dx: 30)) == nil)  // |dy| 35 passes, but |dx| 70 dominates
        #expect(stepper.feed(touch(-60, dx: 0)) == .next)  // vertical now dominates (-95 against 70)
    }

    @Test func aGestureThatIsHorizontalToTheEndNeverSteps() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-3, dx: 50, .began)) == nil)
        #expect(stepper.feed(touch(-8, dx: 80)) == nil)
        #expect(stepper.feed(touch(0, .ended)) == nil)
    }

    @Test func gestureWithoutAnExplicitBeganStillStarts() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-31)) == .next)
    }

    // MARK: Momentum

    @Test func momentumAfterAFiredGestureIsIgnored() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-40, .began)) == .next)
        #expect(stepper.feed(touch(-20, .ended)) == nil)
        #expect(stepper.feed(momentum(-80, .began)) == nil)
        #expect(stepper.feed(momentum(-60)) == nil)
        #expect(stepper.feed(momentum(-30)) == nil)
        #expect(stepper.feed(momentum(0, .ended)) == nil)
        // A new gesture after the momentum works again.
        #expect(stepper.feed(touch(-40, .began)) == .next)
    }

    @Test func momentumOfASlowGestureNeverSteps() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-10, .began)) == nil)
        #expect(stepper.feed(touch(-5, .ended)) == nil)
        #expect(stepper.feed(momentum(-200, .began)) == nil)
        #expect(stepper.feed(momentum(-200)) == nil)
    }

    @Test func aNewTouchDuringMomentumStartsAFreshGesture() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-40, .began)) == .next)
        #expect(stepper.feed(touch(0, .ended)) == nil)
        #expect(stepper.feed(momentum(-50, .began)) == nil)
        #expect(stepper.feed(touch(-35, .began)) == .next)  // the user swiped again before the momentum ended
        #expect(stepper.feed(momentum(-50)) == nil)
    }

    @Test func cancelledGestureResets() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(-20, .began)) == nil)
        #expect(stepper.feed(touch(0, .cancelled)) == nil)
        #expect(stepper.feed(touch(-20, .began)) == nil)
    }

    @Test func mayBeginAndStationaryCarryNothing() {
        var stepper = ScrollStepper(threshold: 30)
        #expect(stepper.feed(touch(0, .mayBegin)) == nil)
        #expect(stepper.feed(touch(-31, .began)) == .next)
        #expect(stepper.feed(touch(0, .stationary)) == nil)
    }

    @Test func defaultThresholdIsPositive() {
        #expect(ScrollStepper().threshold > 0)
    }
}
