import CoreGraphics
import Testing
import LecternCore

struct ScreenPlannerTests {
    private let main = ScreenInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), isMain: true)
    private let ext = ScreenInfo(id: 2, frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080), isMain: false)
    private let ext2 = ScreenInfo(id: 3, frame: CGRect(x: 3432, y: 0, width: 1280, height: 720), isMain: false)

    @Test func noScreens() {
        let p = ScreenPlanner.plan(screens: [], windowed: false, swapped: false)
        #expect(p.audienceScreen == nil)
        #expect(!p.audienceFullscreen)
    }

    @Test func oneScreenIsWindowed() {
        let p = ScreenPlanner.plan(screens: [main], windowed: false, swapped: false)
        #expect(p == ScreenPlanner.Plan(audienceScreen: nil, presenterScreen: 1, audienceFullscreen: false))
    }

    @Test func oneScreenSwapIsNoOp() {
        let a = ScreenPlanner.plan(screens: [main], windowed: false, swapped: false)
        let b = ScreenPlanner.plan(screens: [main], windowed: false, swapped: true)
        #expect(a == b)
    }

    @Test func twoScreensAudienceFullscreenOnExternal() {
        let p = ScreenPlanner.plan(screens: [main, ext], windowed: false, swapped: false)
        #expect(p == ScreenPlanner.Plan(audienceScreen: 2, presenterScreen: 1, audienceFullscreen: true))
    }

    @Test func twoScreensSwapped() {
        let p = ScreenPlanner.plan(screens: [main, ext], windowed: false, swapped: true)
        #expect(p == ScreenPlanner.Plan(audienceScreen: 1, presenterScreen: 2, audienceFullscreen: true))
    }

    @Test func windowedFlagOverridesFullscreen() {
        let p = ScreenPlanner.plan(screens: [main, ext], windowed: true, swapped: false)
        #expect(!p.audienceFullscreen)
        #expect(p.presenterScreen == 1)
        #expect(p.audienceScreen == 2)
    }

    @Test func threeScreensUseFirstNonMainForAudience() {
        let p = ScreenPlanner.plan(screens: [main, ext, ext2], windowed: false, swapped: false)
        #expect(p == ScreenPlanner.Plan(audienceScreen: 2, presenterScreen: 1, audienceFullscreen: true))
        let s = ScreenPlanner.plan(screens: [main, ext, ext2], windowed: false, swapped: true)
        #expect(s == ScreenPlanner.Plan(audienceScreen: 1, presenterScreen: 2, audienceFullscreen: true))
    }

    @Test func mainNeedNotBeFirstInArray() {
        let p = ScreenPlanner.plan(screens: [ext, main, ext2], windowed: false, swapped: false)
        #expect(p.presenterScreen == 1)
        #expect(p.audienceScreen == 2)
    }

    @Test func noScreenFlaggedMainUsesFirst() {
        let a = ScreenInfo(id: 10, frame: .zero, isMain: false)
        let b = ScreenInfo(id: 11, frame: .zero, isMain: false)
        let p = ScreenPlanner.plan(screens: [a, b], windowed: false, swapped: false)
        #expect(p.presenterScreen == 10)
        #expect(p.audienceScreen == 11)
    }
}
