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

    @Test func bothVolumeUsagesOnPressAdvance() {
        #expect(ShutterRemote.command(usagePage: 0x0C, usage: 0xE9, value: 1) == .next)
        #expect(ShutterRemote.command(usagePage: 0x0C, usage: 0xEA, value: 1) == .next)
    }

    @Test func releasesAndOtherElementsAreIgnored() {
        #expect(ShutterRemote.command(usagePage: 0x0C, usage: 0xE9, value: 0) == nil)
        #expect(ShutterRemote.command(usagePage: 0x0C, usage: 0xEA, value: 0) == nil)
        #expect(ShutterRemote.command(usagePage: 0x0C, usage: 0xFFFF_FFFF, value: 1) == nil)
        #expect(ShutterRemote.command(usagePage: 0x0C, usage: 0xE2, value: 1) == nil)
        #expect(ShutterRemote.command(usagePage: 0x01, usage: 0xE9, value: 1) == nil)
        #expect(ShutterRemote.command(usagePage: 0x07, usage: 0x4F, value: 1) == nil)
    }
}
