import Foundation
import Testing
import LecternCore

struct LaunchOptionsTests {
    @Test func emptyArgumentsGiveDefaults() throws {
        let o = try LaunchOptions.parse([])
        #expect(o == LaunchOptions())
        #expect(o.pdfPath == nil)
        #expect(!o.windowed)
    }

    @Test func positionalPDFAndWindowed() throws {
        let o = try LaunchOptions.parse(["deck.pdf", "--windowed"])
        #expect(o.pdfPath == "deck.pdf")
        #expect(o.windowed)
        #expect(o.page == nil)
    }

    @Test func pageWithEquals() throws {
        let o = try LaunchOptions.parse(["--page=3", "deck.pdf"])
        #expect(o.page == 3)
        #expect(o.pdfPath == "deck.pdf")
    }

    @Test func pageWithSeparateValue() throws {
        let o = try LaunchOptions.parse(["deck.pdf", "--page", "12"])
        #expect(o.page == 12)
    }

    @Test func pageZeroIsError() {
        #expect(throws: LaunchError.badPage("0")) { try LaunchOptions.parse(["--page", "0"]) }
        #expect(throws: LaunchError.badPage("0")) { try LaunchOptions.parse(["--page=0"]) }
    }

    @Test func pageNegativeOrNonNumericIsError() {
        #expect(throws: LaunchError.badPage("-2")) { try LaunchOptions.parse(["--page", "-2"]) }
        #expect(throws: LaunchError.badPage("x")) { try LaunchOptions.parse(["--page=x"]) }
    }

    @Test func pageMissingValueIsError() {
        #expect(throws: LaunchError.missingValue("--page")) { try LaunchOptions.parse(["--page"]) }
        #expect(throws: LaunchError.missingValue("--page")) { try LaunchOptions.parse(["--page", "--windowed"]) }
    }

    @Test func unknownFlagIsError() {
        #expect(throws: LaunchError.unknownFlag("--bogus")) { try LaunchOptions.parse(["--bogus"]) }
        #expect(throws: LaunchError.unknownFlag("-x")) { try LaunchOptions.parse(["-x"]) }
    }

    @Test func missingPDFArgumentIsAllowed() throws {
        let o = try LaunchOptions.parse(["--windowed"])
        #expect(o.pdfPath == nil)
        #expect(o.resolvedPDFURL() == nil)
    }

    @Test func secondPositionalIsError() {
        #expect(throws: LaunchError.unexpectedArgument("b.pdf")) {
            try LaunchOptions.parse(["a.pdf", "b.pdf"])
        }
    }

    @Test func processSerialNumberIsIgnored() throws {
        let o = try LaunchOptions.parse(["-psn_0_12345"])
        #expect(o == LaunchOptions())
    }

    @Test func appKitPairsAreIgnored() throws {
        let o = try LaunchOptions.parse(["-NSDocumentRevisionsDebugMode", "YES", "deck.pdf", "-AppleLanguages", "(en)"])
        #expect(o.pdfPath == "deck.pdf")
    }

    @Test func helpAndVersion() throws {
        #expect(try LaunchOptions.parse(["--help"]).showHelp)
        #expect(try LaunchOptions.parse(["-h"]).showHelp)
        #expect(try LaunchOptions.parse(["--version"]).showVersion)
        #expect(LaunchOptions.versionString.contains(LecternVersion.current))
    }

    @Test func helpWinsOverOtherErrors() throws {
        #expect(try LaunchOptions.parse(["--bogus", "--help"]).showHelp)
        #expect(try LaunchOptions.parse(["--help", "--bogus"]).showHelp)
        #expect(try LaunchOptions.parse(["a.pdf", "b.pdf", "-h"]).showHelp)
        #expect(try LaunchOptions.parse(["--page", "0", "--help"]).showHelp)
        #expect(throws: LaunchError.unknownFlag("--bogus")) { try LaunchOptions.parse(["--bogus"]) }
    }

    @Test func usageHidesQAFlags() {
        #expect(!LaunchOptions.usage.contains("qa-"))
        #expect(LaunchOptions.usage.contains("--windowed"))
        #expect(LaunchOptions.usage.contains("--page"))
    }

    @Test func estimateFlagsDefaultToThePortugueseSpeedAndFifteenPercent() throws {
        let o = try LaunchOptions.parse(["deck.pdf"])
        #expect(o.wordsPerMinute == 130)
        #expect(o.marginPercent == 15)
        #expect(o.speechEstimator == SpeechEstimator.default)
    }

    @Test func wpmAndMargin() throws {
        let o = try LaunchOptions.parse(["--wpm", "150", "deck.pdf", "--margin=20"])
        #expect(o.wordsPerMinute == 150)
        #expect(o.marginPercent == 20)
        #expect(o.pdfPath == "deck.pdf")
        #expect(o.speechEstimator.wordsPerMinute == 150)
        #expect(abs(o.speechEstimator.margin - 0.20) < 1e-12)
        let p = try LaunchOptions.parse(["--wpm=110.5", "--margin", "7.5"])
        #expect(p.wordsPerMinute == 110.5)
        #expect(p.marginPercent == 7.5)
        #expect(try LaunchOptions.parse(["--margin", "0"]).marginPercent == 0)
    }

    @Test func badWpmAndMargin() {
        #expect(throws: LaunchError.badWPM("0")) { try LaunchOptions.parse(["--wpm", "0"]) }
        #expect(throws: LaunchError.badWPM("-5")) { try LaunchOptions.parse(["--wpm=-5"]) }
        #expect(throws: LaunchError.badWPM("fast")) { try LaunchOptions.parse(["--wpm", "fast"]) }
        #expect(throws: LaunchError.badMargin("100")) { try LaunchOptions.parse(["--margin", "100"]) }
        #expect(throws: LaunchError.badMargin("-1")) { try LaunchOptions.parse(["--margin=-1"]) }
        #expect(throws: LaunchError.badMargin("x")) { try LaunchOptions.parse(["--margin", "x"]) }
        #expect(throws: LaunchError.missingValue("--wpm")) { try LaunchOptions.parse(["--wpm"]) }
        #expect(throws: LaunchError.missingValue("--margin")) { try LaunchOptions.parse(["--margin", "--windowed"]) }
    }

    @Test func usageListsTheEstimateFlags() {
        #expect(LaunchOptions.usage.contains("--wpm"))
        #expect(LaunchOptions.usage.contains("--margin"))
    }

    @Test func remoteIsOnByDefault() throws {
        let o = try LaunchOptions.parse(["deck.pdf"])
        #expect(!o.noRemote)
        #expect(o.remoteNames.isEmpty)
    }

    @Test func noRemoteFlag() throws {
        let o = try LaunchOptions.parse(["--no-remote", "deck.pdf", "--windowed"])
        #expect(o.noRemote && o.windowed && o.pdfPath == "deck.pdf")
        #expect(LaunchOptions.usage.contains("--no-remote"))
    }

    @Test func remoteNameParsedAndRepeated() throws {
        #expect(try LaunchOptions.parse(["--remote", "Presenter"]).remoteNames == ["Presenter"])
        #expect(try LaunchOptions.parse(["--remote=Presenter", "deck.pdf"]).remoteNames == ["Presenter"])
        let o = try LaunchOptions.parse(["--remote", "AB Shutter", "deck.pdf", "--remote=Doosl"])
        #expect(o.remoteNames == ["AB Shutter", "Doosl"])
        #expect(o.pdfPath == "deck.pdf")
        #expect(LaunchOptions.usage.contains("--remote NAME"))
    }

    @Test func remoteMissingValueIsError() {
        #expect(throws: LaunchError.missingValue("--remote")) { try LaunchOptions.parse(["--remote"]) }
        #expect(throws: LaunchError.missingValue("--remote")) { try LaunchOptions.parse(["--remote", "--windowed"]) }
        #expect(throws: LaunchError.missingValue("--remote")) { try LaunchOptions.parse(["--remote="]) }
    }

    @Test func remoteAndNoRemoteConflict() throws {
        #expect(throws: LaunchError.conflictingRemoteFlags) { try LaunchOptions.parse(["--remote", "x", "--no-remote"]) }
        #expect(throws: LaunchError.conflictingRemoteFlags) { try LaunchOptions.parse(["--no-remote", "--remote=x"]) }
        #expect(try LaunchOptions.parse(["--no-remote", "--help"]).showHelp)
        #expect(try LaunchOptions.parse(["--remote", "x", "--no-remote", "-h"]).showHelp)
    }

    @Test func qaFlags() throws {
        let o = try LaunchOptions.parse([
            "deck.pdf", "--qa-script", "next,shot:a", "--qa-out", "/tmp/out", "--qa-quit",
        ])
        #expect(o.qaScript == [.key("next"), .shot("a")])
        #expect(o.qaOut == URL(fileURLWithPath: "/tmp/out"))
        #expect(o.qaQuitWhenDone)
    }

    @Test func qaScriptWithEqualsAndQuitStepImpliesQuit() throws {
        let o = try LaunchOptions.parse(["--qa-script=page:2,quit"])
        #expect(o.qaScript == [.page(2), .quit])
        #expect(o.qaQuitWhenDone)
    }

    @Test func noQuitWithoutFlagOrStep() throws {
        let o = try LaunchOptions.parse(["--qa-script=next"])
        #expect(!o.qaQuitWhenDone)
    }

    @Test func badQAScriptIsError() {
        #expect(throws: (any Error).self) { try LaunchOptions.parse(["--qa-script", "frobnicate"]) }
    }

    @Test func qaScriptMissingValue() {
        #expect(throws: LaunchError.missingValue("--qa-script")) { try LaunchOptions.parse(["--qa-script"]) }
    }

    @Test func resolvedPDFURLRelativeAbsoluteAndTilde() throws {
        let cwd = URL(fileURLWithPath: "/work/dir")
        #expect(try LaunchOptions.parse(["x.pdf"]).resolvedPDFURL(currentDirectory: cwd)?.path == "/work/dir/x.pdf")
        #expect(try LaunchOptions.parse(["/abs/y.pdf"]).resolvedPDFURL(currentDirectory: cwd)?.path == "/abs/y.pdf")
        #expect(try LaunchOptions.parse(["../z.pdf"]).resolvedPDFURL(currentDirectory: cwd)?.path == "/work/z.pdf")
        let home = try LaunchOptions.parse(["~/d.pdf"]).resolvedPDFURL(currentDirectory: cwd)
        #expect(home?.path == NSHomeDirectory() + "/d.pdf")
    }
}
