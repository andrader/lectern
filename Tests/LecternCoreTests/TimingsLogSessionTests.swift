import Foundation
import Testing
import LecternCore

struct TimingsLogSessionTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let t0 = Date(timeIntervalSince1970: 1_796_739_300)  // 2026-12-08 14:15:00 UTC
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
    private let pdf = URL(fileURLWithPath: "/talks/main.pdf")

    private func rows(_ secs: Double) -> [SlideTimingsCSV.Row] {
        [.init(label: "1", firstPage: 1, pages: 1, seconds: secs, visits: 1)]
    }

    /// In-memory file system: records every write, and `exists` sees the created files.
    final class Disk: @unchecked Sendable {
        var files: [String: String] = [:]
        var writes: [(path: String, createNew: Bool)] = []
        var failing = false
        func writer(_ data: Data, _ url: URL, _ createNew: Bool) throws {
            if failing { throw CocoaError(.fileWriteNoPermission) }
            if createNew, files[url.path] != nil { throw CocoaError(.fileWriteFileExists) }
            files[url.path] = String(decoding: data, as: UTF8.self)
            writes.append((url.path, createNew))
        }
    }

    private func session(_ disk: Disk) -> TimingsLogSession {
        TimingsLogSession(pdf: pdf, timeZone: utc, exists: { disk.files[$0.path] != nil }, writer: disk.writer)
    }

    @Test func nameIsChosenOnceAndReused() {
        let disk = Disk()
        var s = session(disk)
        let first = s.update(rows: rows(1), enabled: true, trigger: .event, now: at(0))
        let url = URL(fileURLWithPath: "/talks/main.timings-20261208-141500.csv")
        #expect(first == .wrote(url, isFirst: true))
        let second = s.update(rows: rows(2), enabled: true, trigger: .event, now: at(60))  // a minute later
        #expect(second == .wrote(url, isFirst: false))
        #expect(disk.files.keys.sorted() == [url.path])
        #expect(disk.writes.map(\.createNew) == [true, false])
        #expect(disk.files[url.path] == SlideTimingsCSV.render(rows(2)))
    }

    @Test func existingNameGetsSuffixForANewSession() {
        let disk = Disk()
        disk.files["/talks/main.timings-20261208-141500.csv"] = "old"
        var s = session(disk)
        _ = s.update(rows: rows(1), enabled: true, trigger: .event, now: at(0))
        #expect(s.fileURL?.lastPathComponent == "main.timings-20261208-141500-2.csv")
        #expect(disk.files["/talks/main.timings-20261208-141500.csv"] == "old")
    }

    @Test func endSessionStartsANewFileAndKeepsTheOldOne() {
        let disk = Disk()
        var s = session(disk)
        _ = s.update(rows: rows(5), enabled: true, trigger: .event, now: at(0))
        s.endSession()
        let next = s.update(rows: rows(1), enabled: true, trigger: .event, now: at(10))
        #expect(next == .wrote(URL(fileURLWithPath: "/talks/main.timings-20261208-141510.csv"), isFirst: true))
        #expect(disk.files.count == 2)
        #expect(disk.files["/talks/main.timings-20261208-141500.csv"] == SlideTimingsCSV.render(rows(5)))
    }

    @Test func identicalContentSkipsTheWrite() {
        let disk = Disk()
        var s = session(disk)
        _ = s.update(rows: rows(1), enabled: true, trigger: .event, now: at(0))
        let again = s.update(rows: rows(1), enabled: true, trigger: .event, now: at(1))
        #expect(again == .unchanged(s.fileURL!))
        #expect(disk.writes.count == 1)
    }

    @Test func periodicWritesOnlyAfterFifteenSeconds() {
        let disk = Disk()
        var s = session(disk)
        _ = s.update(rows: rows(1), enabled: true, trigger: .event, now: at(0))
        #expect(s.update(rows: rows(2), enabled: true, trigger: .periodic, now: at(14.9)) == .skipped)
        #expect(disk.writes.count == 1)
        if case .wrote(_, let first) = s.update(rows: rows(3), enabled: true, trigger: .periodic, now: at(15)) {
            #expect(!first)
        } else {
            Issue.record("expected a periodic write at 15 s")
        }
        #expect(s.update(rows: rows(4), enabled: true, trigger: .periodic, now: at(20)) == .skipped)
        #expect(disk.writes.count == 2)
        // An event write is never throttled.
        if case .wrote = s.update(rows: rows(5), enabled: true, trigger: .event, now: at(21)) {} else {
            Issue.record("expected an event write")
        }
    }

    @Test func nothingWrittenWhenDisabledOrWithoutRows() {
        let disk = Disk()
        var s = session(disk)
        #expect(s.update(rows: rows(1), enabled: false, trigger: .event, now: at(0)) == .skipped)
        #expect(s.update(rows: [], enabled: true, trigger: .event, now: at(1)) == .skipped)
        #expect(disk.writes.isEmpty)
        #expect(s.fileURL == nil)
    }

    @Test func switchingOffKeepsTheFileAndOnResumesIt() {
        let disk = Disk()
        var s = session(disk)
        _ = s.update(rows: rows(1), enabled: true, trigger: .event, now: at(0))
        #expect(s.update(rows: rows(2), enabled: false, trigger: .event, now: at(5)) == .skipped)
        #expect(disk.files[s.fileURL!.path] == SlideTimingsCSV.render(rows(1)))
        _ = s.update(rows: rows(3), enabled: true, trigger: .event, now: at(9))
        #expect(disk.files.count == 1)
        #expect(disk.files[s.fileURL!.path] == SlideTimingsCSV.render(rows(3)))
    }

    @Test func failureIsReportedOnceAndRetried() {
        let disk = Disk()
        disk.failing = true
        var s = session(disk)
        let a = s.update(rows: rows(1), enabled: true, trigger: .event, now: at(0))
        let b = s.update(rows: rows(2), enabled: true, trigger: .event, now: at(1))
        guard case .failed(_, let logA) = a, case .failed(_, let logB) = b else {
            Issue.record("expected failures"); return
        }
        #expect(logA && !logB)
        #expect(s.fileURL == nil)
        disk.failing = false
        let c = s.update(rows: rows(3), enabled: true, trigger: .event, now: at(2))
        #expect(c == .wrote(URL(fileURLWithPath: "/talks/main.timings-20261208-141502.csv"), isFirst: true))
        // A failure after a success is reported again only in a later session; the file stays.
        disk.failing = true
        _ = s.update(rows: rows(4), enabled: true, trigger: .event, now: at(3))
        #expect(s.fileURL != nil)
    }

    @Test func realWriterIsAtomicLeavesNoTempFilesAndNeverClobbersOnCreate() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lectern-log-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let deck = dir.appendingPathComponent("deck.pdf")
        var s = TimingsLogSession(pdf: deck, timeZone: utc)
        for n in 1...5 {
            _ = s.update(rows: rows(Double(n)), enabled: true, trigger: .event, now: at(0))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names == ["deck.timings-20261208-141500.csv"])
        let url = try #require(s.fileURL)
        #expect(try String(contentsOf: url, encoding: .utf8) == SlideTimingsCSV.render(rows(5)))
        // A second session in the same second must not overwrite: it takes the -2 name.
        var other = TimingsLogSession(pdf: deck, timeZone: utc)
        _ = other.update(rows: rows(9), enabled: true, trigger: .event, now: at(0))
        #expect(other.fileURL?.lastPathComponent == "deck.timings-20261208-141500-2.csv")
        #expect(try String(contentsOf: url, encoding: .utf8) == SlideTimingsCSV.render(rows(5)))
        #expect(throws: (any Error).self) { try TimingsLogSession.fileWriter(Data("x".utf8), url, true) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 2)
    }
}
