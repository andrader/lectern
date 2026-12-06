import Foundation
import Testing
import LecternCore

struct SlideTimingsCSVTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let t0 = Date(timeIntervalSinceReferenceDate: 5_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    private func row(_ label: String, _ first: Int, _ pages: Int, _ secs: Double, _ visits: Int) -> SlideTimingsCSV.Row {
        .init(label: label, firstPage: first, pages: pages, seconds: secs, visits: visits)
    }

    @Test func headerRowsAndTotal() {
        let csv = SlideTimingsCSV.render([row("1", 1, 1, 72.44, 1), row("2", 2, 3, 10, 2)])
        #expect(csv == """
            slide label,first page,pages,seconds,visits
            1,1,1,72.4,1
            2,2,3,10.0,2
            total,,4,82.4,3

            """)
    }

    @Test func totalSumsTheRoundedRows() {
        let csv = SlideTimingsCSV.render([row("1", 1, 1, 1.24, 1), row("2", 2, 1, 1.24, 1)])
        #expect(csv.contains("\n1,1,1,1.2,1\n2,2,1,1.2,1\ntotal,,2,2.4,2\n"))
    }

    @Test func decimalSeparatorIsADotWhateverTheLocale() {
        // The formatter is built from integers: no Locale is consulted, so de_DE/pt_BR cannot give "72,4".
        #expect(SlideTimingsCSV.seconds(72.44) == "72.4")
        #expect(SlideTimingsCSV.seconds(1234.5) == "1234.5")
        #expect(SlideTimingsCSV.seconds(0) == "0.0")
        #expect(SlideTimingsCSV.seconds(-3) == "0.0")
        #expect(SlideTimingsCSV.seconds(.nan) == "0.0")
        let csv = SlideTimingsCSV.render([row("a", 1, 1, 1234.5, 1)])
        #expect(csv.contains(",1234.5,") && csv.contains("total,,1,1234.5,1"))
        // The comma only appears as the CSV separator: 5 fields per data row.
        #expect(csv.split(separator: "\n")[1].split(separator: ",").count == 5)
    }

    @Test func hiddenFirstPageUsesFirstVisiblePageForLabelAndFirstPage() {
        // Slide at pages 1...3 (0-based), first page hidden.
        let map = OverlayMap(overlays: [0, 0, 1, 2, 0], hidden: [false, true, false, false, false])
        let labels = PageLabelProvider(pageCount: 5, pdfpc: nil, pdfLabels: [nil, "H", "V", "V", nil])
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 2, slideStart: 1, at: at(0))
        acc.start(at: at(0))
        acc.pause(at: at(5))
        let rows = SlideTimingsCSV.rows(from: acc, at: at(9), map: map, labels: labels)
        #expect(rows == [row("V", 3, 3, 5, 1)])  // pages = all 3 pages of the slide
    }

    @Test func fullyHiddenSlideFallsBackToItsFirstPage() {
        let map = OverlayMap(overlays: [0, 1], hidden: [true, true])
        let labels = PageLabelProvider(pageCount: 2, pdfpc: nil, pdfLabels: [nil, nil])
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 0, slideStart: 0, at: at(0))
        acc.start(at: at(0))
        let rows = SlideTimingsCSV.rows(from: acc, at: at(1), map: map, labels: labels)
        #expect(rows == [row("1", 1, 2, 1, 1)])
    }

    @Test func emptyRowsStillRenderHeaderAndTotal() {
        #expect(SlideTimingsCSV.render([]) == "slide label,first page,pages,seconds,visits\ntotal,,0,0.0,0\n")
    }

    @Test func quotingFollowsRFC4180() {
        #expect(SlideTimingsCSV.quote("plain") == "plain")
        #expect(SlideTimingsCSV.quote("a,b") == "\"a,b\"")
        #expect(SlideTimingsCSV.quote("say \"hi\"") == "\"say \"\"hi\"\"\"")
        #expect(SlideTimingsCSV.quote("a\nb") == "\"a\nb\"")
        let csv = SlideTimingsCSV.render([row("x,y", 1, 1, 1, 1)])
        #expect(csv.contains("\n\"x,y\",1,1,1.0,1\n"))
    }

    @Test func rowsFollowDeckOrderSkipUnshownAndGroupOverlays() {
        // Pages: 0 | 1 2 3 | 4 | 5   (slides start at 0, 1, 4, 5)
        let map = OverlayMap(overlays: [0, 0, 1, 2, 0, 0])
        let labels = PageLabelProvider(pageCount: 6, pdfpc: nil, pdfLabels: [nil, "A", "A", "A", "B", nil])
        var acc = SlideTimingAccumulator()
        acc.pageChanged(to: 4, slideStart: 4, at: at(0))
        acc.start(at: at(0))
        acc.pageChanged(to: 1, slideStart: 1, at: at(3))
        acc.pageChanged(to: 2, slideStart: 1, at: at(5))
        acc.pause(at: at(9))
        let rows = SlideTimingsCSV.rows(from: acc, at: at(20), map: map, labels: labels)
        #expect(rows == [row("A", 2, 3, 6, 1), row("B", 5, 1, 3, 1)])
    }

    @Test func fileNameUsesLocalTimeStamp() {
        let pdf = URL(fileURLWithPath: "/talks/main.pdf")
        // 2026-12-08 14:15:00 UTC
        let date = Date(timeIntervalSince1970: 1_796_739_300)
        let url = SlideTimingsCSV.fileURL(forPDF: pdf, date: date, timeZone: utc, exists: { _ in false })
        #expect(url.path == "/talks/main.timings-20261208-141500.csv")
        let sp = TimeZone(identifier: "America/Sao_Paulo")!  // UTC-3
        let local = SlideTimingsCSV.fileURL(forPDF: pdf, date: date, timeZone: sp, exists: { _ in false })
        #expect(local.lastPathComponent == "main.timings-20261208-111500.csv")
    }

    @Test func fileNameAvoidsCollisions() {
        let pdf = URL(fileURLWithPath: "/talks/main.pdf")
        let date = Date(timeIntervalSince1970: 1_796_739_300)
        let taken: Set<String> = [
            "/talks/main.timings-20261208-141500.csv",
            "/talks/main.timings-20261208-141500-2.csv",
        ]
        let url = SlideTimingsCSV.fileURL(forPDF: pdf, date: date, timeZone: utc, exists: { taken.contains($0.path) })
        #expect(url.lastPathComponent == "main.timings-20261208-141500-3.csv")
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lectern-csv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func writesNextToPDFAndNeverOverwrites() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pdf = dir.appendingPathComponent("deck.pdf")
        let date = Date(timeIntervalSince1970: 1_796_739_300)
        let rows = [row("1", 1, 1, 2, 1)]
        let first = try #require(try SlideTimingsCSV.write(rows: rows, forPDF: pdf, date: date, timeZone: utc))
        let second = try #require(try SlideTimingsCSV.write(rows: rows, forPDF: pdf, date: date, timeZone: utc))
        #expect(first.lastPathComponent == "deck.timings-20261208-141500.csv")
        #expect(second.lastPathComponent == "deck.timings-20261208-141500-2.csv")
        #expect(try String(contentsOf: first, encoding: .utf8) == SlideTimingsCSV.render(rows))
    }

    @Test func writesNothingWhenNoRows() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let result = try SlideTimingsCSV.write(
            rows: [], forPDF: dir.appendingPathComponent("deck.pdf"), date: Date(), timeZone: utc)
        #expect(result == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func writesNothingWhenDisabled() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let result = try SlideTimingsCSV.write(
            rows: [row("1", 1, 1, 2, 1)], forPDF: dir.appendingPathComponent("deck.pdf"),
            date: Date(), timeZone: utc, enabled: SlideTimingsCSV.shouldWrite(flag: false, storedDefault: false))
        #expect(result == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func shouldWriteIsFlagOrStoredDefault() {
        #expect(!SlideTimingsCSV.shouldWrite(flag: false, storedDefault: false))
        #expect(SlideTimingsCSV.shouldWrite(flag: true, storedDefault: false))
        #expect(SlideTimingsCSV.shouldWrite(flag: false, storedDefault: true))
        #expect(SlideTimingsCSV.shouldWrite(flag: true, storedDefault: true))
    }

    @Test func unwritableFolderThrowsInsteadOfCrashing() throws {
        let dir = try makeTempDir()
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? fm.removeItem(at: dir)
        }
        #expect(throws: (any Error).self) {
            try SlideTimingsCSV.write(
                rows: [row("1", 1, 1, 2, 1)], forPDF: dir.appendingPathComponent("deck.pdf"),
                date: Date(), timeZone: utc)
        }
    }
}
