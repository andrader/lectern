import Foundation
import Testing
import LecternCore

struct TimerModelTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    @Test func startsIdleWithZeroElapsed() {
        let t = TimerModel()
        #expect(t.state == .idle)
        #expect(t.elapsed(at: at(100)) == 0)
    }

    @Test func runningAccumulates() {
        var t = TimerModel()
        t.start(at: at(0))
        #expect(t.state == .running)
        #expect(t.elapsed(at: at(5)) == 5)
        #expect(t.elapsed(at: at(65)) == 65)
    }

    @Test func pauseFreezesAndResumeAccumulates() {
        var t = TimerModel()
        t.start(at: at(0))
        t.pause(at: at(10))
        #expect(t.state == .paused)
        #expect(t.elapsed(at: at(500)) == 10)
        t.start(at: at(100))
        #expect(t.state == .running)
        #expect(t.elapsed(at: at(105)) == 15)
        t.pause(at: at(110))
        #expect(t.elapsed(at: at(999)) == 20)
    }

    @Test func toggleCycle() {
        var t = TimerModel()
        t.toggle(at: at(0))
        #expect(t.state == .running)
        t.toggle(at: at(3))
        #expect(t.state == .paused)
        t.toggle(at: at(10))
        #expect(t.state == .running)
        #expect(t.elapsed(at: at(12)) == 5)
    }

    @Test func startWhileRunningDoesNotReset() {
        var t = TimerModel()
        t.start(at: at(0))
        t.start(at: at(5))
        #expect(t.elapsed(at: at(8)) == 8)
    }

    @Test func pauseWhenNotRunningIsNoOp() {
        var t = TimerModel()
        t.pause(at: at(5))
        #expect(t.state == .idle)
        #expect(t.elapsed(at: at(9)) == 0)
    }

    @Test func resetReturnsToIdle() {
        var t = TimerModel()
        t.start(at: at(0))
        t.pause(at: at(30))
        t.reset()
        #expect(t == TimerModel())
        #expect(t.elapsed(at: at(100)) == 0)
        t.start(at: at(100))
        #expect(t.elapsed(at: at(101)) == 1)
    }

    @Test func clockGoingBackwardsNeverNegative() {
        var t = TimerModel()
        t.start(at: at(10))
        #expect(t.elapsed(at: at(5)) == 0)
    }

    @Test func formatting() {
        #expect(TimerModel.format(0) == "00:00")
        #expect(TimerModel.format(5.9) == "00:05")
        #expect(TimerModel.format(65) == "01:05")
        #expect(TimerModel.format(599) == "09:59")
        #expect(TimerModel.format(3599) == "59:59")
        #expect(TimerModel.format(3600) == "1:00:00")
        #expect(TimerModel.format(3725) == "1:02:05")
        #expect(TimerModel.format(36000) == "10:00:00")
        #expect(TimerModel.format(-65) == "-01:05")
        #expect(TimerModel.format(-0.5) == "00:00")
        #expect(TimerModel.format(.nan) == "00:00")
    }

    @Test func formattingHugeValuesClampsInsteadOfTrapping() {
        #expect(TimerModel.format(1e300) == "999:59:59")
        #expect(TimerModel.format(-1e300) == "-999:59:59")
        #expect(TimerModel.format(Double.greatestFiniteMagnitude) == "999:59:59")
        #expect(TimerModel.format(.infinity) == "00:00")
        #expect(TimerModel.format(-.infinity) == "00:00")
        #expect(TimerModel.format(Double(Int.max)) == "999:59:59")
    }
}
