import Foundation
import Testing
import LecternCore

struct ShutterRemoteTests {
    @Test func defaultNamesMatchCaseInsensitively() {
        #expect(ShutterRemote.matches(productName: "Selfie"))
        #expect(ShutterRemote.matches(productName: "AB Shutter3"))
        #expect(ShutterRemote.matches(productName: "my SHUTTER remote"))
        #expect(ShutterRemote.matches(productName: "selfie stick"))
    }

    @Test func otherDevicesDoNotMatch() {
        #expect(!ShutterRemote.matches(productName: "MX Keys S"))
        #expect(!ShutterRemote.matches(productName: "Apple Internal Keyboard / Trackpad"))
        #expect(!ShutterRemote.matches(productName: ""))
        #expect(!ShutterRemote.matches(productName: nil))
    }

    @Test func customNamesReplaceTheDefaults() {
        #expect(ShutterRemote.matches(productName: "Kensington Presenter", names: ["presenter"]))
        #expect(ShutterRemote.matches(productName: "Doosl", names: ["nothing", "DOOSL"]))
        #expect(!ShutterRemote.matches(productName: "AB Shutter3", names: ["presenter"]))
        #expect(!ShutterRemote.matches(productName: "Anything", names: [""]))
        #expect(!ShutterRemote.matches(productName: "Anything", names: []))
    }

    @Test func bothVolumeUsagesAreDownsAndUps() {
        #expect(ShutterRemote.buttonEvent(usagePage: 0x0C, usage: 0xE9, value: 1) == .down)
        #expect(ShutterRemote.buttonEvent(usagePage: 0x0C, usage: 0xEA, value: 1) == .down)
        #expect(ShutterRemote.buttonEvent(usagePage: 0x0C, usage: 0xE9, value: 0) == .up)
        #expect(ShutterRemote.buttonEvent(usagePage: 0x0C, usage: 0xEA, value: 0) == .up)
    }

    @Test func otherElementsAndValuesAreIgnored() {
        #expect(ShutterRemote.buttonEvent(usagePage: 0x0C, usage: 0xFFFF_FFFF, value: 1) == nil)
        #expect(ShutterRemote.buttonEvent(usagePage: 0x0C, usage: 0xE2, value: 1) == nil)
        #expect(ShutterRemote.buttonEvent(usagePage: 0x01, usage: 0xE9, value: 1) == nil)
        #expect(ShutterRemote.buttonEvent(usagePage: 0x07, usage: 0x4F, value: 1) == nil)
        #expect(ShutterRemote.buttonEvent(usagePage: 0x0C, usage: 0xE9, value: 2) == nil)
        #expect(ShutterRemote.buttonEvent(usagePage: 0x0C, usage: 0xE9, value: -1) == nil)
    }
}

struct RemoteActionTests {
    @Test(arguments: [
        (RemoteGesture.tap, RemoteVideoState.none, RemoteAction.next),
        (.tap, .notStarted, .playVideo),
        (.tap, .playing, .pauseVideo),
        (.tap, .paused, .resumeVideo),
        (.tap, .ended, .next),
        (.doubleTap, .none, .previous),
        (.doubleTap, .notStarted, .previous),
        (.doubleTap, .playing, .stopVideo),
        (.doubleTap, .paused, .stopVideo),
        (.doubleTap, .ended, .stopVideo),
        (.hold, .none, .next),
        (.hold, .notStarted, .next),
        (.hold, .playing, .next),
        (.hold, .paused, .next),
        (.hold, .ended, .next),
    ])
    func everyCell(gesture: RemoteGesture, video: RemoteVideoState, expected: RemoteAction) {
        #expect(RemoteAction.action(for: gesture, video: video) == expected)
    }
}

struct ShutterGestureDecoderTests {
    @Test func tapFiresAtTheEndOfTheWindowNotBefore() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 10) == nil)
        #expect(decoder.up(at: 10.1) == nil)
        #expect(decoder.deadline == 10.25)
        #expect(decoder.expire(at: 10.249) == nil)
        #expect(decoder.deadline == 10.25)
        #expect(decoder.expire(at: 10.25) == .tap)
        #expect(decoder.deadline == nil)
        #expect(decoder.expire(at: 11) == nil)
    }

    @Test func upJustUnderTheHoldDurationIsATap() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 5) == nil)
        #expect(decoder.up(at: 5.199) == nil)
        #expect(decoder.expire(at: 5.249) == nil)
        #expect(decoder.expire(at: 5.25) == .tap)
    }

    @Test(arguments: [0.150, 0.180, 0.249])
    func secondDownInsideTheWindowIsADoubleTapAndItsUpsAreIgnored(gap: TimeInterval) {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 5) == nil)
        #expect(decoder.up(at: 5.1) == nil)
        #expect(decoder.down(at: 5 + gap) == .doubleTap)
        #expect(decoder.deadline == nil)
        #expect(decoder.up(at: 5 + gap + 0.1) == nil)
        #expect(decoder.expire(at: 6) == nil)
        // The next press starts clean.
        #expect(decoder.down(at: 7) == nil)
        #expect(decoder.up(at: 7.1) == nil)
        #expect(decoder.expire(at: 7.25) == .tap)
    }

    @Test func doubleTapBeforeTheFirstUpIgnoresBothUps() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.down(at: 0.125) == .doubleTap)
        #expect(decoder.up(at: 0.15) == nil)
        #expect(decoder.up(at: 0.25) == nil)
        #expect(decoder.deadline == nil)
    }

    @Test func longPressIsAHoldAtTheUpAndNeverATap() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.expire(at: 0.25) == nil)  // still down: nothing yet
        #expect(decoder.up(at: 0.34) == .hold)
        #expect(decoder.deadline == nil)
        #expect(decoder.expire(at: 1) == nil)
    }

    @Test func holdUpInsideTheWindowCancelsTheTap() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.up(at: 0.2) == .hold)
        #expect(decoder.expire(at: 0.25) == nil)
    }

    @Test func windowEndingWhileHeldWaitsForTheUp() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.deadline == 1.0)
        #expect(decoder.expire(at: 0.25) == nil)
        #expect(decoder.expire(at: 0.299) == nil)
        #expect(decoder.up(at: 0.3) == .hold)
        #expect(decoder.deadline == nil)
    }

    @Test func strayUpAfterATapIsIgnored() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.up(at: 0.1) == nil)
        #expect(decoder.up(at: 0.3) == nil)
        #expect(decoder.expire(at: 0.3) == .tap)
    }

    @Test func lostUpBecomesAHoldAfterOneSecond() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.expire(at: 0.999) == nil)
        #expect(decoder.deadline == 1.0)
        #expect(decoder.expire(at: 1.0) == .hold)
        #expect(decoder.deadline == nil)
        #expect(decoder.up(at: 1.5) == nil)  // the up that was thought lost
        #expect(decoder.expire(at: 2) == nil)
    }

    @Test func downAfterALostUpStartsCleanly() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.expire(at: 1.0) == .hold)
        #expect(decoder.down(at: 3) == nil)
        #expect(decoder.up(at: 3.1) == nil)
        #expect(decoder.expire(at: 3.25) == .tap)
    }

    @Test func downAfterTheWindowIsAFreshPress() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.up(at: 0.1) == nil)
        #expect(decoder.expire(at: 0.251) == .tap)
        #expect(decoder.down(at: 0.251) == nil)
        #expect(decoder.deadline == 1.251)
        #expect(decoder.up(at: 0.35) == nil)
        #expect(decoder.deadline == 0.501)
        #expect(decoder.expire(at: 0.501) == .tap)
    }

    @Test func lateDownWithoutExpireReplacesThePendingPress() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.up(at: 0.1) == nil)
        #expect(decoder.down(at: 0.251) == nil)
        #expect(decoder.up(at: 0.35) == nil)
        #expect(decoder.deadline == 0.501)
    }

    @Test func triplePressIsADoubleTapThenAFreshPendingPress() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.up(at: 0.1) == nil)
        #expect(decoder.down(at: 0.125) == .doubleTap)
        #expect(decoder.up(at: 0.2) == nil)
        #expect(decoder.down(at: 0.25) == nil)
        #expect(decoder.up(at: 0.35) == nil)
        #expect(decoder.expire(at: 0.499) == nil)
        #expect(decoder.expire(at: 0.5) == .tap)
    }

    @Test func separateTapsAreEachATap() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.down(at: 0) == nil)
        #expect(decoder.up(at: 0.09) == nil)
        #expect(decoder.expire(at: 0.25) == .tap)
        #expect(decoder.down(at: 3) == nil)
        #expect(decoder.up(at: 3.09) == nil)
        #expect(decoder.expire(at: 3.25) == .tap)
    }

    @Test func upWithNothingPendingAndExpireWithNothingPendingAreNil() {
        var decoder = ShutterGestureDecoder()
        #expect(decoder.up(at: 1) == nil)
        #expect(decoder.expire(at: 100) == nil)
        #expect(decoder.deadline == nil)
    }

    @Test func resetDropsThePendingPressAndOwedUps() {
        var decoder = ShutterGestureDecoder()
        _ = decoder.down(at: 0)
        decoder.reset()
        #expect(decoder.deadline == nil)
        #expect(decoder.expire(at: 1) == nil)
        #expect(decoder.up(at: 1.1) == nil)

        _ = decoder.down(at: 2)
        #expect(decoder.down(at: 2.1) == .doubleTap)
        decoder.reset()
        // The ups owed after the double tap are forgotten too: a fresh press is judged on its own.
        #expect(decoder.down(at: 3) == nil)
        #expect(decoder.up(at: 3.34) == .hold)
    }
}
