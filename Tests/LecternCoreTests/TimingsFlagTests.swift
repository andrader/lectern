import Foundation
import Testing
import LecternCore

struct TimingsFlagTests {
    @Test func offByDefault() throws {
        #expect(try LaunchOptions.parse(["deck.pdf"]).timings == false)
    }

    @Test func flagAlone() throws {
        let o = try LaunchOptions.parse(["--timings"])
        #expect(o.timings)
        #expect(o.pdfPath == nil)
    }

    @Test func flagWithOtherOptionsBeforeAndAfterThePath() throws {
        let a = try LaunchOptions.parse(["--timings", "--windowed", "--page", "3", "deck.pdf"])
        #expect(a.timings && a.windowed && a.page == 3 && a.pdfPath == "deck.pdf")
        let b = try LaunchOptions.parse(["deck.pdf", "--page=2", "--timings", "--windowed"])
        #expect(b.timings && b.windowed && b.page == 2 && b.pdfPath == "deck.pdf")
    }

    @Test func usageListsTheFlag() {
        #expect(LaunchOptions.usage.contains("--timings"))
    }

    /// Runs scripts/lectern in dry-run mode and returns the words of the `open` command it would run.
    private func shimCommand(_ arguments: [String]) throws -> [String] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [root.appendingPathComponent("scripts/lectern").path] + arguments
        var env = ProcessInfo.processInfo.environment
        env["LECTERN_SHIM_DRY_RUN"] = "1"
        process.environment = env
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    @Test func shimPassesTimingsThrough() throws {
        let words = try shimCommand(["--timings", "--windowed"])
        let args = try #require(words.firstIndex(of: "--args").map { Array(words[($0 + 1)...]) })
        #expect(args == ["--timings", "--windowed"])
        #expect(words.prefix(3) == ["open", "-n", "-a"])
    }

    @Test func shimPassesNoReloadThrough() throws {
        let words = try shimCommand(["--no-reload", "--windowed"])
        let args = try #require(words.firstIndex(of: "--args").map { Array(words[($0 + 1)...]) })
        #expect(args == ["--no-reload", "--windowed"])
    }

    @Test func shimPassesRemoteFlagsThrough() throws {
        let words = try shimCommand(["--no-remote", "--remote", "Doosl", "--remote=Other"])
        let args = try #require(words.firstIndex(of: "--args").map { Array(words[($0 + 1)...]) })
        #expect(args == ["--no-remote", "--remote", "Doosl", "--remote=Other"])
    }

    @Test func shimPassesWpmAndMarginThrough() throws {
        let words = try shimCommand(["--wpm", "150", "--margin=20", "--margin", "10"])
        let args = try #require(words.firstIndex(of: "--args").map { Array(words[($0 + 1)...]) })
        #expect(args == ["--wpm", "150", "--margin=20", "--margin", "10"])
    }

    @Test func shimPassesTimingsWithPdfFirst() throws {
        let package = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Package.swift").path
        let words = try shimCommand(["--timings", "--page", "4", package])
        let args = try #require(words.firstIndex(of: "--args").map { Array(words[($0 + 1)...]) })
        #expect(args.count == 4)
        #expect(args[0].hasSuffix("/Package.swift"))
        #expect(Array(args.dropFirst()) == ["--timings", "--page", "4"])
    }
}
