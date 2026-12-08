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

    @Test func bothVolumeUsagesOnPressCount() {
        #expect(ShutterRemote.isPress(usagePage: 0x0C, usage: 0xE9, value: 1))
        #expect(ShutterRemote.isPress(usagePage: 0x0C, usage: 0xEA, value: 1))
    }

    @Test func releasesAndOtherElementsAreIgnored() {
        #expect(!ShutterRemote.isPress(usagePage: 0x0C, usage: 0xE9, value: 0))
        #expect(!ShutterRemote.isPress(usagePage: 0x0C, usage: 0xEA, value: 0))
        #expect(!ShutterRemote.isPress(usagePage: 0x0C, usage: 0xFFFF_FFFF, value: 1))
        #expect(!ShutterRemote.isPress(usagePage: 0x0C, usage: 0xE2, value: 1))
        #expect(!ShutterRemote.isPress(usagePage: 0x01, usage: 0xE9, value: 1))
        #expect(!ShutterRemote.isPress(usagePage: 0x07, usage: 0x4F, value: 1))
    }
}

struct ShutterPressDecoderTests {
    @Test func singlePressIsNextOnlyAfterTheWindow() {
        var decoder = ShutterPressDecoder()
        #expect(decoder.press(at: 10) == nil)
        #expect(decoder.deadline == 10.25)
        #expect(decoder.expire(at: 10.249) == nil)
        #expect(decoder.deadline == 10.25)
        #expect(decoder.expire(at: 10.25) == .next)
        #expect(decoder.deadline == nil)
        #expect(decoder.expire(at: 11) == nil)
    }

    @Test(arguments: [0.150, 0.180, 0.249])
    func secondPressInsideTheWindowIsPreviousAndNothingAdvances(gap: TimeInterval) {
        var decoder = ShutterPressDecoder()
        #expect(decoder.press(at: 5) == nil)
        #expect(decoder.press(at: 5 + gap) == .previous)
        #expect(decoder.deadline == nil)
        #expect(decoder.expire(at: 6) == nil)
    }

    @Test func secondPressAfterTheWindowIsAFreshSinglePress() {
        var decoder = ShutterPressDecoder()
        #expect(decoder.press(at: 0) == nil)
        #expect(decoder.expire(at: 0.251) == .next)
        #expect(decoder.press(at: 0.251) == nil)
        #expect(decoder.deadline == 0.501)
        #expect(decoder.expire(at: 0.501) == .next)
    }

    @Test func lateSecondPressWithoutExpireReplacesThePendingOne() {
        var decoder = ShutterPressDecoder()
        #expect(decoder.press(at: 0) == nil)
        #expect(decoder.press(at: 0.251) == nil)
        #expect(decoder.deadline == 0.501)
    }

    @Test func triplePressIsPreviousThenNext() {
        var decoder = ShutterPressDecoder()
        #expect(decoder.press(at: 0) == nil)
        #expect(decoder.press(at: 0.125) == .previous)
        #expect(decoder.press(at: 0.25) == nil)
        #expect(decoder.expire(at: 0.499) == nil)
        #expect(decoder.expire(at: 0.5) == .next)
    }

    @Test func separatePressesAreEachNext() {
        var decoder = ShutterPressDecoder()
        #expect(decoder.press(at: 0) == nil)
        #expect(decoder.expire(at: 0.25) == .next)
        #expect(decoder.press(at: 3) == nil)
        #expect(decoder.expire(at: 3.25) == .next)
    }

    @Test func expireWithNothingPendingIsNil() {
        var decoder = ShutterPressDecoder()
        #expect(decoder.expire(at: 100) == nil)
        #expect(decoder.deadline == nil)
    }

    @Test func resetDropsThePendingPress() {
        var decoder = ShutterPressDecoder()
        _ = decoder.press(at: 0)
        decoder.reset()
        #expect(decoder.deadline == nil)
        #expect(decoder.expire(at: 1) == nil)
    }
}
